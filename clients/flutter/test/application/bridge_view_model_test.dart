// End-to-end presentation flows with in-memory dependencies, no OS plugins,
// accounts, real pipes, bots, network probes or proxy controller.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:message_bridge/application/bridge_view_model.dart';
import 'package:message_bridge/data/engine.dart';
import 'package:message_bridge/data/repository.dart';
import 'package:message_bridge/data/runtime.dart';
import 'package:message_bridge/desktop/desktop.dart';
import 'package:message_bridge/guard/connection_guard.dart';
import 'package:message_bridge/application/contract.dart';

const _hook =
    'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=testing-only';
const _session = 'mock-session';
const _owner = '示例账号甲';
const _route = {'addr': 'localhost', 'port': 17890, 'proxy_type': 'socks5'};

/// Stream callbacks and the state/write queues dispatch as microtasks.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

class _Store implements KeyValueStore {
  final values = <String, String>{};
  bool locked = false;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    if (locked) throw StateError('storage unavailable');
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class _Desktop implements DesktopServices {
  bool autoStart = false;
  bool awake = false;
  bool failRelease = false;
  int permissions = 0;
  final notices = <String>[];
  final tray = <String>[];

  @override
  Future<void> setAwake(bool enabled) async {
    awake = enabled;
    if (!enabled && failRelease) throw StateError('release failed');
  }

  @override
  Future<bool> getAutoStart() async => autoStart;

  @override
  Future<void> setAutoStart(bool enabled) async => autoStart = enabled;

  @override
  Future<void> requestNotificationPermission() async => permissions++;

  @override
  Future<void> notify(String title, String body) async {
    notices.add('$title $body');
  }

  @override
  Future<void> updateTray({
    required String status,
    required bool running,
    bool canToggle = true,
    String? indicator,
  }) async {
    tray.add(status);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'Unexpected platform operation: ${invocation.memberName}',
  );
}

class _Controller implements ProxyController {
  int writes = 0;
  int probes = 0;

  @override
  void cancel() {}

  @override
  Future<NodeSnapshot> snapshot(int port) async {
    expect(port, 17890);
    return const NodeSnapshot(
      revision: 'test',
      selected: 'fake-node',
      candidates: ['alternate'],
    );
  }

  @override
  Future<List<String>> testBatch(
    int port,
    NodeSnapshot current,
    List<String> names,
  ) async {
    probes++;
    return [];
  }

  @override
  Future<NodeSnapshot> select(
    int port,
    NodeSnapshot current,
    String target, {
    required bool restore,
  }) async {
    writes++;
    throw const ControllerUnavailable();
  }
}

class _Worker implements Worker {
  _Worker(this.request);
  final Packet request;
  final _stream = StreamController<Packet>();
  final controls = <Packet>[];

  @override
  Stream<Packet> get events => _stream.stream;

  bool get stopped => _stream.isClosed;

  void emit(String event, [Packet values = const {}]) =>
      _stream.add({'event': event, ...values});

  @override
  Future<void> send(Packet value) async {
    if (stopped) throw const EngineFailure('closed');
    controls.add(value);
  }

  @override
  Future<void> stop() async {
    if (!stopped) unawaited(_stream.close());
  }
}

class _Engine implements Engine {
  final workers = <_Worker>[];
  String? failCommand;
  String? holdCommand;

  Iterable<_Worker> all(String command) =>
      workers.where((w) => w.request['cmd'] == command);

  _Worker last(String command) => all(command).last;

  @override
  Future<Worker> launch(Packet request, {bool Function()? cancelled}) async {
    if (cancelled?.call() ?? false) throw const EngineFailure('cancelled');
    final command = request['cmd'] as String;
    if (command == 'run' ||
        command == 'login' ||
        command == 'contacts' ||
        command == 'logout') {
      expect(
        workers.where(
          (worker) =>
              !worker.stopped &&
              const [
                'run',
                'login',
                'contacts',
                'logout',
              ].contains(worker.request['cmd']),
        ),
        isEmpty,
      );
    }
    final child = _Worker(request);
    workers.add(child);
    if (command == holdCommand) return child;
    if (command == failCommand) {
      child.emit('error', {'code': 'network', 'message': 'private-error'});
      return child;
    }
    switch (command) {
      case 'test':
        child.emit('tested');
      case 'alert':
        child.emit('alerted');
      case 'probe':
        child.emit('probed');
      case 'logout':
        child.emit('logged_out');
    }
    return child;
  }
}

class _Fixture {
  _Fixture() {
    addTearDown(() async {
      await close();
      expect(engine.workers.every((child) => child.stopped), isTrue);
    });
  }
  final vault = _Store();
  final preferences = _Store();
  final engine = _Engine();
  final desktop = _Desktop();
  final controller = _Controller();
  bool proxyError = false;
  bool useDirect = false;
  Duration refreshInterval = const Duration(seconds: 6);
  late final repository = BridgeRepository(vault, preferences);
  BridgeViewModel? _current;

  Future<BridgeViewModel> open({bool configured = true}) async {
    final model = BridgeViewModel(
      repository: repository,
      engine: engine,
      keys: configured ? AppKeys(1, '0' * 32) : null,
      desktop: desktop,
      controller: controller,
      detectProxy: () async {
        if (proxyError) throw const FormatException();
        return useDirect ? null : Map<String, dynamic>.from(_route);
      },
      proxyRefreshInterval: refreshInterval,
      hasNetwork: () async => true,
      onQuit: () async {},
    );
    _current = model;
    await model.initialize();
    return model;
  }

  Future<void> close() async {
    final previous = _current;
    _current = null;
    if (previous != null) {
      await previous.shutdown();
      previous.dispose();
    }
  }

  Future<void> authorize({int id = 101}) async {
    engine.last('login').emit('authorized', {
      'user_id': id,
      'session': _session,
      'name': _owner,
    });
    await _settle();
  }

  Future<BridgeViewModel> ready({bool start = false}) async {
    final model = await open();
    await authorize();
    await model.saveWebhook(_hook);
    if (start) {
      await model.start();
      engine.last('run').emit('online', {'user_id': 101, 'ms': 36});
      await _settle();
    }
    return model;
  }
}

void main() {
  test('invalid system proxy cannot keep a less strict filter alive', () async {
    final f = _Fixture();
    final vm = await f.ready(start: true);
    await vm.setFilterMuted(false);
    final old = f.engine.last('run');
    expect(old.request['filter_muted'], isFalse);
    f.proxyError = true;
    await expectLater(vm.setFilterMuted(true), throwsA(isA<EngineFailure>()));
    expect(vm.running, isFalse);
    expect(vm.filterMuted, isTrue);
    expect(old.stopped, isTrue);
    expect(f.desktop.awake, isFalse);
    f.proxyError = false;
    await vm.start();
    expect(f.engine.last('run').request['filter_muted'], isTrue);
  });

  test('storage failure does not enable proxy or group writes', () async {
    final f = _Fixture();
    final vm = await f.ready(start: true);
    f.preferences.locked = true;
    try {
      await expectLater(
        vm.saveProtection((
          switchNode: true,
          group: true,
          desktop: true,
          delay: 15,
        )),
        throwsA(isA<EngineFailure>()),
      );
      expect(vm.protection, defaultProtection);
      await expectLater(
        vm.setFilterMuted(false),
        throwsA(isA<EngineFailure>()),
      );
      expect(vm.running, isFalse);
      expect(f.engine.last('run').stopped, isTrue);
      expect(vm.filterMuted, isTrue);
    } finally {
      f.preferences.locked = false;
    }
  });

  test('automatic route change replaces only the current worker', () async {
    final f = _Fixture()..refreshInterval = const Duration(milliseconds: 10);
    final vm = await f.ready(start: true);
    final old = f.engine.last('run');
    f.useDirect = true;
    for (var n = 0; n < 100 && !old.stopped; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await _settle();
    expect(old.stopped, isTrue);
    expect(f.engine.all('run').length, 2);
    expect(f.engine.last('run').request['proxy'], isNull);
    await vm.stop();
    f.useDirect = false;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(f.engine.all('run').length, 2);
  });

  test('missing keys show setup without starting the engine', () async {
    final f = _Fixture();
    // Even corrupt user settings must not redirect a preview build to a retry.
    f.preferences.values['proxy'] = 'invalid';
    final vm = await f.open(configured: false);
    expect(vm.phase, BridgePhase.setup);
    expect(vm.issue, isEmpty);
    expect(f.engine.workers, isEmpty);
    expect(f.vault.values, isEmpty);
  });

  test(
    'QR login, password retry and explicit scope consent before first run',
    () async {
      final f = _Fixture();
      final vm = await f.open();
      final login = f.engine.last('login');
      expect(vm.phase, BridgePhase.login);
      expect(login.request['proxy'], _route);
      login.emit('qr', {'url': 'tg://login?token=placeholder'});
      await _settle();
      expect(vm.qrUrl, isNotNull);
      login.emit('password');
      await _settle();
      expect(vm.needsPassword, isTrue);
      expect(vm.qrUrl, isNull);
      await vm.submitPassword('  example  ');
      expect(login.controls.single, {
        'cmd': 'password',
        'password': '  example  ',
      });
      expect(vm.passwordPending, isTrue);
      login.emit('password', {'invalid': true});
      await _settle();
      expect(vm.issue, isNotEmpty);
      expect(vm.passwordPending, isFalse);
      await vm.submitPassword('second try');
      await f.authorize();
      expect(vm.phase, BridgePhase.target);
      expect(vm.needsPassword, isFalse);
      expect(vm.passwordPending, isFalse);
      expect(login.stopped, isTrue);
      expect(f.vault.values.values.single, contains(_session));
      await vm.testWebhook(_hook);
      expect(f.engine.last('test').request, {'cmd': 'test', 'webhook': _hook});
      expect(vm.delivered, 0);
      expect(vm.webhook, isEmpty);
      await vm.saveWebhook(_hook);
      expect(vm.phase, BridgePhase.scope);
      expect(f.engine.all('run'), isEmpty);
      expect(vm.protection, defaultProtection);
      await vm.start();
      expect(vm.phase, BridgePhase.panel);
      expect(vm.running, isTrue);
      expect(f.desktop.awake, isTrue);
      final run = f.engine.last('run');
      expect(run.request['expected_user_id'], 101);
      expect(run.request['filter_muted'], isTrue);
      expect(run.request['webhook'], _hook);
      expect(f.desktop.permissions, 1);
      expect(vm.protection.group, isFalse);
      expect(vm.protection.switchNode, isFalse);
      run.emit('online', {'user_id': 101, 'ms': 49});
      run.emit('heartbeat', {'ms': 21});
      await _settle();
      expect(vm.status, BridgeStatus.online);
      expect(vm.node, 'fake-node');
      expect(vm.latencyMs, 21);
      expect(vm.lastCheck, isNotNull);
      expect(f.desktop.tray.last, isNotEmpty);
      expect(f.preferences.values.toString(), isNot(contains('example')));
    },
  );

  test('locked secret store never falls back to plaintext', () async {
    final f = _Fixture();
    f.vault.locked = true;
    final vm = await f.open();
    await f.authorize();
    expect(vm.issue, isNotEmpty);
    expect(vm.phase, BridgePhase.setup);
    expect(f.preferences.values, isEmpty);
    expect(f.engine.all('run'), isEmpty);
  });

  test(
    'saved running intent resumes, explicit pause preserves login but prevents restart',
    () async {
      final f = _Fixture();
      final vm = await f.ready(start: true);
      final first = f.engine.last('run');
      await vm.setKeepAwake(false);
      expect(f.desktop.awake, isFalse);
      await vm.setLaunchOnLogin(true);
      await vm.setFilterMuted(false);
      await vm.saveFavorites({202, 303});
      await vm.saveProtection((
        switchNode: true,
        desktop: false,
        group: true,
        delay: 60,
      ));
      expect(first.stopped, isTrue);
      expect(f.engine.last('run').request['filter_muted'], isFalse);
      await f.close();
      expect(f.desktop.awake, isFalse);
      final second = await f.open();
      expect(second.running, isTrue);
      expect(second.launchOnLogin, isTrue);
      expect(second.keepAwake, isFalse);
      expect(second.filterMuted, isFalse);
      expect(second.protection, (
        switchNode: true,
        desktop: false,
        group: true,
        delay: 60,
      ));
      expect(second.favorites, {202, 303});
      expect(
        f.engine.last('run').request['favorite_ids'],
        unorderedEquals([202, 303]),
      );
      await second.stop();
      final runs = f.engine.all('run').length;
      await f.close();
      final third = await f.open();
      expect(third.phase, BridgePhase.panel);
      expect(third.running, isFalse);
      expect(f.engine.all('run'), hasLength(runs));
      expect(f.engine.all('login'), hasLength(1));
    },
  );

  test(
    'delivery failures stay local, status and alert traffic never inflate totals',
    () async {
      final f = _Fixture();
      final vm = await f.ready(start: true);
      await vm.saveProtection((
        switchNode: true,
        desktop: true,
        group: true,
        delay: 15,
      ));
      final worker = f.engine.last('run');
      worker.emit('delivery', {'ok': true, 'message': 'private-body'});
      worker.emit('delivery', {
        'ok': false,
        'reason': 'rejected',
        'message': 'private-body',
      });
      worker.emit('delivery', {'ok': false, 'reason': 'timeout'});
      await _settle();
      expect(vm.status, BridgeStatus.online);
      expect(vm.delivered, 1);
      expect(vm.failed, 2);
      expect(vm.lastDelivery, isNotNull);
      expect(f.desktop.notices, hasLength(1));
      expect(f.engine.all('alert'), isEmpty);
      worker.emit('retry', {'reason': 'flood', 'seconds': 60});
      await _settle();
      final alert = f.engine.last('alert');
      expect(alert.request['kind'], 'flood');
      expect(alert.request['webhook'], _hook);
      expect(alert.request.keys, isNot(contains('session')));
      expect(alert.request.keys, isNot(contains('api_hash')));
      expect(f.controller.probes, 0);
      expect(f.controller.writes, 0);
      expect(vm.delivered, 1);
      expect(vm.failed, 2);
      expect(vm.logs.where((e) => e.issue).length, greaterThanOrEqualTo(2));
      for (final secret in [
        _session,
        _owner,
        'private-body',
        _hook,
        'fake-node',
      ]) {
        expect(f.preferences.values.toString(), isNot(contains(secret)));
        expect(f.desktop.notices.toString(), isNot(contains(secret)));
      }
      await vm.clearLogs();
      expect(vm.logs, isEmpty);
      expect(vm.delivered, 1);
    },
  );

  test(
    'wrong online account stops listening without deleting a valid login',
    () async {
      final f = _Fixture();
      final vm = await f.ready(start: true);
      final worker = f.engine.last('run');
      worker.emit('online', {'user_id': 909, 'ms': 8});
      worker.emit('delivery', {'ok': true});
      await _settle();
      expect(vm.running, isFalse);
      expect(vm.status, BridgeStatus.failed);
      expect(vm.delivered, 0);
      expect(f.desktop.awake, isFalse);
      expect(worker.stopped, isTrue);
      expect((await f.repository.restore())?.session.id, 101);
    },
  );

  test('revoked login clears account even when power release fails', () async {
    final f = _Fixture();
    final vm = await f.ready(start: true);
    await vm.saveProtection((
      switchNode: false,
      desktop: true,
      group: true,
      delay: 30,
    ));
    f.desktop.failRelease = true;
    f.engine.last('run').emit('error', {
      'code': 'auth',
      'message': 'private-error',
    });
    await _settle();
    expect(vm.running, isFalse);
    expect(vm.phase, BridgePhase.login);
    expect(vm.webhook, isEmpty);
    expect(await f.repository.restore(), isNull);
    expect(f.engine.last('alert').request['kind'], 'auth');
    expect(f.engine.last('login').stopped, isFalse);
    expect(vm.issue, isNot(contains('private-error')));
    f.desktop.failRelease = false;
  });

  test(
    'contact updates use one session and apply only matching request IDs',
    () async {
      final f = _Fixture();
      final vm = await f.ready(start: true);
      final worker = f.engine.last('run');
      final response = vm.loadContacts();
      await _settle();
      final id = worker.controls.single['request_id'] as int;
      void page(int requestId, int user, {bool done = true}) =>
          worker.emit('contacts', {
            'user_id': 101,
            'request_id': requestId,
            'items': [
              {'id': user, 'name': '示例联系人$user'},
            ],
            'done': done,
          });
      page(id + 1, 999);
      page(id, 202, done: false);
      page(id, 303);
      expect((await response).map((c) => c.id), [202, 303]);
      expect(f.engine.all('contacts'), isEmpty);
      await vm.saveFavorites({202});
      expect(worker.controls.last, {
        'cmd': 'set_favorites',
        'favorite_ids': [202],
      });
      await expectLater(vm.saveFavorites({101}), throwsA(isA<EngineFailure>()));
      expect(vm.favorites, {202});
      await vm.stop();
      final standalone = vm.loadContacts();
      await _settle();
      final child = f.engine.last('contacts');
      child.emit('contacts', {
        'request_id': child.request['request_id'],
        'user_id': 909,
        'items': <Object>[],
        'done': true,
      });
      await expectLater(standalone, throwsA(isA<EngineFailure>()));
      expect(child.stopped, isTrue);
      expect(vm.favorites, {202});
      expect(f.preferences.values.toString(), isNot(contains('示例联系人')));
    },
  );

  test(
    'manual stop cancels an outstanding contact request immediately',
    () async {
      final f = _Fixture();
      final vm = await f.ready(start: true);
      final cancelled = expectLater(
        vm.loadContacts(),
        throwsA(isA<EngineFailure>()),
      );
      await _settle();
      await vm.stop();
      await cancelled;
      expect(vm.running, isFalse);
      expect(f.desktop.awake, isFalse);
      expect(await f.repository.restore(), isNotNull);
    },
  );

  test(
    'logout network failure keeps the profile; success isolates the next account',
    () async {
      final f = _Fixture();
      final vm = await f.ready(start: true);
      await vm.saveFavorites({202});
      f.engine.last('run').emit('delivery', {'ok': true});
      await _settle();
      f.engine.failCommand = 'logout';
      await expectLater(vm.logout(), throwsA(isA<EngineFailure>()));
      expect(vm.issue, isNot(contains('private-error')));
      expect(vm.running, isFalse);
      expect(vm.favorites, {202});
      expect(await f.repository.restore(), isNotNull);
      f.engine.failCommand = null;
      f.engine.holdCommand = 'logout';
      final logout = vm.logout();
      await _settle();
      await expectLater(vm.loadContacts(), throwsA(isA<EngineFailure>()));
      expect(f.engine.all('contacts'), isEmpty);
      f.engine.last('logout').emit('logged_out');
      await logout;
      expect(vm.phase, BridgePhase.login);
      expect(await f.repository.restore(), isNull);
      expect(vm.delivered, 0);
      expect(vm.favorites, isEmpty);
      await f.authorize(id: 505);
      expect(vm.phase, BridgePhase.target);
      expect(vm.webhook, isEmpty);
      expect(vm.favorites, isEmpty);
      expect(vm.logs.where((log) => log.title.contains('送达')), isEmpty);
    },
  );

  test(
    'proxy probes are separate and only saving a valid route restarts the listener',
    () async {
      final f = _Fixture();
      final vm = await f.ready(start: true);
      final original = f.engine.last('run');
      const manual = (mode: ProxyMode.http, host: 'localhost', port: 17891);
      const route = {'proxy_type': 'http', 'addr': 'localhost', 'port': 17891};
      await vm.testProxy(manual);
      final probe = f.engine.last('probe');
      expect(probe.request['proxy'], route);
      expect(probe.request.keys, isNot(contains('session')));
      expect(probe.request.keys, isNot(contains('webhook')));
      expect(vm.proxy, defaultProxy);
      await expectLater(
        vm.saveProxy((mode: ProxyMode.socks5, host: 'localhost', port: 65536)),
        throwsA(isA<EngineFailure>()),
      );
      expect(original.stopped, isFalse);
      await vm.saveProxy(manual);
      expect(original.stopped, isTrue);
      expect(f.engine.last('run').request['proxy'], route);
      expect(await f.repository.loadProxy(), manual);
      await vm.saveProxy((mode: ProxyMode.direct, host: '', port: 0));
      expect(f.engine.last('run').request['proxy'], isNull);
      expect(f.controller.writes, 0);
    },
  );

  test(
    'invalid hooks never launch; a valid replacement restarts with the new target',
    () async {
      final f = _Fixture();
      final vm = await f.ready(start: true);
      final current = f.engine.last('run');
      await expectLater(
        vm.saveWebhook('https://example.invalid'),
        throwsA(isA<EngineFailure>()),
      );
      expect(current.stopped, isFalse);
      expect(vm.webhook, _hook);
      const replacement =
          'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=example_local';
      await vm.saveWebhook(replacement);
      expect(current.stopped, isTrue);
      expect(vm.webhook, replacement);
      expect(f.engine.last('run').request['webhook'], replacement);
      expect((await f.repository.restore())?.hook, replacement);
    },
  );
}
