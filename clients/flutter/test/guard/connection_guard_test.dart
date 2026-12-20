import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:message_bridge/guard/connection_guard.dart';

class _MockController implements ProxyController {
  String selected = 'fixture-original';
  bool available = true;
  bool empty = false;
  int reads = 0;
  final writes = <String>[];
  final batches = <List<String>>[];
  Completer<List<String>>? held;

  @override
  Future<NodeSnapshot> snapshot(int port) async {
    expect(port, 17890);
    reads++;
    if (!available) throw const ControllerUnavailable();
    return NodeSnapshot(
      revision: 'fixture-group',
      selected: selected,
      candidates: List.generate(19, (n) => 'fixture-$n'),
    );
  }

  @override
  void cancel() {}

  @override
  Future<List<String>> testBatch(
    int port,
    NodeSnapshot current,
    List<String> names,
  ) async {
    batches.add(names);
    if (held != null) return held!.future;
    return empty ? [] : names.reversed.toList();
  }

  @override
  Future<NodeSnapshot> select(
    int port,
    NodeSnapshot current,
    String target, {
    required bool restore,
  }) async {
    if (selected != current.selected) throw const SelectionChanged();
    writes.add(target);
    selected = target;
    return snapshot(port);
  }
}

class _Scenario {
  _Scenario(
    this.time, {
    bool switching = true,
    bool group = true,
    String host = 'localhost',
  }) {
    guard = ConnectionGuard(
      controller: proxy,
      automatic: false,
      nowSeconds: () => time.elapsed.inSeconds,
      pause: () async {
        pauses++;
      },
      restart: () async {
        starts++;
        onBoot?.call();
      },
      log: logs.add,
      notify: (title, body) async {
        local.add('$title $body');
      },
      alert: (packet) async {
        alerts.add(packet);
        return sendOk;
      },
    );
    guard.configure(
      autoSwitch: switching,
      localAlerts: true,
      groupAlerts: group,
      threshold: 30,
    );
    guard.start(proxy: {'addr': host, 'port': 17890});
    time.flushMicrotasks();
    online();
  }

  final FakeAsync time;
  final proxy = _MockController();
  final logs = <String>[];
  final local = <String>[];
  final alerts = <Map<String, dynamic>>[];
  bool sendOk = true;
  late final ConnectionGuard guard;
  int starts = 0;
  int pauses = 0;
  void Function()? onBoot;

  List<Object?> get kinds => alerts.map((a) => a['kind'] as Object?).toList();

  void online() => guard.onEvent({'event': 'online', 'ms': 38});

  void lost({String reason = 'network'}) =>
      guard.onEvent({'event': 'retry', 'reason': reason, 'seconds': 120});

  void tick(int seconds) {
    time.elapse(Duration(seconds: seconds));
    guard.tick();
    time.flushMicrotasks();
  }
}

void main() {
  test(
    'short outage silent, notices are one per incident and contain no private data',
    () {
      fakeAsync((time) {
        final s = _Scenario(time, switching: false);
        s.lost();
        s.tick(29);
        expect(s.guard.severity, 1);
        expect(s.guard.latencyMs, isNull);
        s.online();
        s.lost();
        s.tick(29);
        expect(s.alerts, isEmpty);
        s.tick(1);
        s.lost();
        s.tick(4);
        s.online();
        s.online();
        s.tick(0);
        expect(s.kinds, ['down', 'up']);
        expect(s.alerts.last['duration'], 34);
        expect(s.local, hasLength(2));
        expect(s.alerts.toString(), isNot(contains('fixture')));
        expect(s.logs.toString(), isNot(contains('fixture')));
        expect(s.guard.severity, 0);
        expect(s.proxy.writes, isEmpty);
        s.guard.dispose();
      });
    },
  );

  test(
    'requires account-verified online, retains the successful candidate after recovery',
    () {
      fakeAsync((time) {
        final s = _Scenario(time);
        s.lost();
        s.tick(30);
        expect(s.proxy.batches.single, hasLength(12));
        expect(s.proxy.writes, ['fixture-11']);
        expect(s.starts, 1);
        expect(s.pauses, 1);
        s.guard.onEvent({'event': 'heartbeat', 'ms': 21});
        expect(s.guard.severity, 1);
        expect(s.guard.latencyMs, isNull);
        s.online();
        s.tick(60);
        expect(s.kinds, ['down', 'up']);
        expect(s.alerts.last['switched'], isTrue);
        expect(s.guard.nodeName, 'fixture-11');
        expect(s.proxy.writes, hasLength(1));
        s.guard.dispose();
      });
    },
  );

  test(
    'three failed trials roll back, with no new round before 60 seconds',
    () {
      fakeAsync((time) {
        final s = _Scenario(time);
        s.onBoot = s.lost;
        s.lost();
        s.tick(30);
        expect(s.proxy.writes, [
          'fixture-11',
          'fixture-10',
          'fixture-9',
          'fixture-original',
        ]);
        expect(s.starts, 4);
        expect(s.guard.severity, 2);
        s.tick(59);
        expect(s.proxy.batches, hasLength(1));
        s.tick(1);
        expect(s.proxy.batches, hasLength(2));
        expect(s.proxy.batches.last.first, 'fixture-12');
        expect(s.kinds, ['down']);
        s.guard.dispose();
      });
    },
  );

  test('each trial has a 20 second deadline', () {
    fakeAsync((time) {
      final s = _Scenario(time);
      s.lost();
      s.tick(30);
      s.tick(19);
      expect(s.proxy.writes, hasLength(1));
      s.tick(1);
      expect(s.proxy.writes, hasLength(2));
      s.tick(40);
      expect(s.proxy.writes, hasLength(4));
      expect(s.proxy.writes.last, 'fixture-original');
      s.guard.dispose();
    });
  });

  test('manual selection wins while the batch is in flight', () {
    fakeAsync((time) {
      final s = _Scenario(time);
      s.proxy.held = Completer<List<String>>();
      s.lost();
      s.tick(30);
      s.proxy.selected = 'fixture-manual';
      s.tick(3);
      s.proxy.held!.complete(['fixture-1']);
      s.tick(65);
      expect(s.guard.nodeName, 'fixture-manual');
      expect(s.proxy.batches, hasLength(1));
      expect(s.proxy.writes, isEmpty);
      s.guard.dispose();
    });
  });

  test('stop cancels a late batch, status and alerts', () {
    fakeAsync((time) {
      final s = _Scenario(time);
      s.proxy.held = Completer<List<String>>();
      s.lost();
      s.tick(30);
      s.guard.stop();
      s.proxy.held!.complete(['fixture-1']);
      s.online();
      s.tick(180);
      expect(s.starts, 0);
      expect(s.guard.lastCheck, isNull);
      expect(s.proxy.writes, isEmpty);
      expect(s.kinds, ['down']);
      s.guard.dispose();
    });
  });

  test('no controller, no candidates and remote proxy all fail closed', () {
    fakeAsync((time) {
      for (final mode in ['unavailable', 'empty', 'remote']) {
        final s = _Scenario(
          time,
          host: mode == 'remote' ? 'example.invalid' : '127.0.0.1',
        );
        s.proxy.available = mode != 'unavailable';
        s.proxy.empty = mode == 'empty';
        s.lost();
        s.tick(30);
        expect(s.guard.severity, 2);
        if (mode == 'remote') expect(s.proxy.reads, 0);
        if (mode == 'empty') {
          expect(s.proxy.batches.map((batch) => batch.length), [12, 7]);
        }
        expect(s.proxy.writes, isEmpty);
        s.guard.dispose();
      }
    });
  });

  test('offline local-only warning then a single group summary', () {
    fakeAsync((time) {
      final s = _Scenario(time);
      s.guard.network(available: false);
      s.tick(35);
      expect(s.local, hasLength(1));
      expect(s.alerts, isEmpty);
      expect(s.starts, 0);
      expect(s.proxy.batches, isEmpty);
      s.guard.network(available: true);
      expect(s.starts, 1);
      s.online();
      s.tick(0);
      expect(s.kinds, ['summary']);
      expect(s.alerts.single['duration'], 35);
      s.guard.dispose();
    });
  });

  test('undelivered outage converts recovery notice to summary', () {
    fakeAsync((time) {
      final s = _Scenario(time, switching: false);
      s.sendOk = false;
      s.lost();
      s.tick(30);
      s.sendOk = true;
      s.online();
      s.tick(0);
      expect(s.kinds, ['down', 'summary']);
      s.guard.dispose();
    });
  });

  test('webhook errors, throttling and auth do not change the proxy', () {
    fakeAsync((time) {
      final s = _Scenario(time);
      s.guard.onEvent({
        'event': 'delivery',
        'ok': false,
        'reason': 'lookupTimeout',
      });
      expect(s.local, isEmpty);
      for (int i = 0; i < 2; i++) {
        s.guard.onEvent({
          'event': 'delivery',
          'ok': false,
          'reason': 'timeout',
        });
      }
      expect(s.local, hasLength(1));
      expect(s.alerts, isEmpty);
      s.lost();
      s.lost(reason: 'flood');
      s.lost(reason: 'flood');
      s.tick(60);
      s.lost(reason: 'rpc');
      s.tick(60);
      s.guard.terminal(auth: true);
      s.tick(0);
      expect(s.kinds, ['flood', 'service', 'auth']);
      expect(s.proxy.writes, isEmpty);
      expect(s.proxy.batches, isEmpty);
      expect(s.guard.active, isFalse);
      s.guard.dispose();
    });
  });

  test(
    'watchdog honors worker backoff; crashed workers back off and reset on recovery',
    () {
      fakeAsync((time) {
        final s = _Scenario(time, switching: false);
        s.lost();
        s.tick(147);
        expect(s.starts, 0);
        s.tick(1);
        expect(s.starts, 1);
        s.online();
        for (final delay in [4, 8, 16, 32, 60, 60]) {
          final starts = s.starts;
          s.guard.workerExited();
          s.tick(delay - 1);
          expect(s.starts, starts);
          s.tick(1);
          expect(s.starts, starts + 1);
        }
        s.online();
        s.guard.workerExited();
        s.tick(4);
        expect(s.starts, 8);
        s.guard.dispose();
      });
    },
  );
}
