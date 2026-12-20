import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;

import '../data/engine.dart';
import '../data/runtime.dart';
import '../data/repository.dart';
import '../data/contacts.dart';
import '../desktop/desktop.dart';
import '../guard/connection_guard.dart';
import 'contract.dart';
import 'channel.dart';

part 'account.dart';
part 'monitor.dart';

/// Coordinates one active account. All user-visible failures are selected
/// locally; the engine's payload, raw exceptions and names never enter logs.
final class BridgeViewModel extends BridgePresenter {
  BridgeViewModel({
    required BridgeRepository repository,
    required Engine engine,
    required Future<AppKeys?> Function() loadKeys,
    required DesktopServices desktop,
    required ProxyController controller,
    required Future<void> Function() onQuit,
    Future<bool> Function()? hasNetwork,
    this.proxyRefreshInterval = const Duration(seconds: 6),
    Future<Packet?> Function() detectProxy = detectSystemProxy,
  }) : _repository = repository,
       _loadKeys = loadKeys,
       _desktop = desktop,
       _channel = AccountChannel(engine),
       _tasks = EngineTasks(engine),
       _detectProxy = detectProxy,
       _exit = onQuit {
    _guard = ConnectionGuard(
      controller: controller,
      hasNetwork: hasNetwork,
      pause: _pauseWorker,
      restart: _restartWorker,
      log: (message) => _record(
        message,
        error: RegExp('失败|中断|异常|不可用|错误|超时').hasMatch(message),
      ),
      notify: _desktop.notify,
      alert: _alert,
    )..addListener(_changed);
  }
  final BridgeRepository _repository;
  final DesktopServices _desktop;
  final Future<AppKeys?> Function() _loadKeys;
  final Future<Packet?> Function() _detectProxy;
  final Future<void> Function() _exit;
  final AccountChannel _channel;
  final EngineTasks _tasks;
  final _writes = SerialQueue();
  final _lifecycle = SerialQueue();
  late final ConnectionGuard _guard;
  AppKeys? _keys;
  AccountData? _account;
  Preferences _prefs = Preferences();
  Packet? _route;
  ContactRequest? _contacts;
  int _nextRequest = 0;
  bool _closing = false;
  bool _loggingOut = false;
  Timer? _passwordTimer;
  @override
  bool passwordPending = false;
  void _passwordFinished() {
    _passwordTimer?.cancel();
    passwordPending = false;
  }

  Timer? _dayTimer;
  final Duration proxyRefreshInterval;
  Timer? _proxyTimer;
  bool _checkingProxy = false;
  @override
  BridgePhase phase = BridgePhase.loading;
  BridgeStatus _status = BridgeStatus.stopped;
  @override
  BridgeStatus get status => running && _guard.severity > 0
      ? (_guard.severity == 2 ? BridgeStatus.failed : BridgeStatus.retrying)
      : _status;
  @override
  bool running = false;
  @override
  String get accountName => _account?.session.name ?? '';
  String _note = '';
  @override
  String get note =>
      _guard.status.isNotEmpty && running ? _guard.status : _note;
  @override
  String issue = '';
  @override
  String? qrUrl;
  @override
  bool needsPassword = false;
  @override
  String get webhook => _account?.hook ?? '';
  @override
  ProxyConfig proxy = defaultProxy;
  @override
  GuardConfig get protection => _prefs.guard;
  @override
  bool get filterMuted => _prefs.muted;
  @override
  bool get keepAwake => _prefs.awake;
  @override
  bool launchOnLogin = false;
  @override
  int get delivered => _prefs.delivered;
  @override
  int get failed => _prefs.failed;
  @override
  DateTime? get lastDelivery => _prefs.lastDelivery;
  @override
  DateTime? get lastCheck => _guard.lastCheck;
  @override
  int? get latencyMs => _guard.latencyMs;
  @override
  String get node => _guard.nodeName;
  @override
  Set<int> get favorites => _account?.favorites ?? const <int>{};
  @override
  List<JournalItem> get logs => List.unmodifiable(_prefs.logs);

  @override
  Future<void> initialize() => _lifecycle.run(() async {
    if (_closing || running) return;
    phase = BridgePhase.loading;
    issue = '';
    _changed();
    try {
      _keys = await _loadKeys();
      try {
        launchOnLogin = await _desktop.getAutoStart();
      } catch (_) {
        launchOnLogin = false;
      }
      proxy = await _repository.loadProxy();
      if (_keys == null) {
        phase = BridgePhase.setup;
        _changed();
        return;
      }
      final saved = await _repository.restore();
      if (saved == null) {
        await _beginLogin();
      } else {
        await _activate(saved);
        if (phase == BridgePhase.panel && _prefs.resume) await _start();
      }
    } catch (e) {
      if (phase == BridgePhase.loading) phase = BridgePhase.setup;
      _report(e, '无法恢复本机设置，请检查配置文件和系统安全存储。');
    }
  });

  Future<void> _activate(AccountData data) async {
    final prefs = await _repository.loadState(data.session.id);
    _account = data;
    _prefs = prefs;
    _configure();
    phase = webhook.isEmpty
        ? BridgePhase.target
        : (_prefs.confirmed ? BridgePhase.panel : BridgePhase.scope);
    _proxyTimer?.cancel();
    _dayTimer?.cancel();
    _dayTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      final day = _prefs.day;
      _prefs.rollover(DateTime.now());
      if (day != _prefs.day) _changed();
    });
    _changed();
  }

  void _changed() {
    if (_closing) return;
    notifyListeners();
    final text = switch (status) {
      BridgeStatus.stopped => '已停止',
      BridgeStatus.connecting => '正在连接',
      BridgeStatus.online => '提醒运行中',
      BridgeStatus.retrying => '正在重连',
      BridgeStatus.failed => '连接异常',
    };
    unawaited(
      _desktop
          .updateTray(
            status: text,
            running: running,
            canToggle: phase == BridgePhase.panel,
          )
          .catchError((Object _) {}),
    );
  }

  void _record(String title, {bool error = false, String detail = ''}) {
    if (_account == null || _closing) return;
    _prefs.record(title, detail: detail, issue: error);
    unawaited(
      _persist().catchError((Object _) {
        issue = '本机设置保存失败，请检查系统存储。';
        _changed();
      }),
    );
    _changed();
  }

  Future<void> _persist() {
    final id = _account?.session.id;
    final prefs = _prefs;
    if (id == null) return Future.value();
    return _writes.run(() => _repository.writeState(id, prefs));
  }

  void _report(Object error, String fallback) {
    issue = switch (error) {
      EngineFailure(code: 'webhook') => '机器人地址无效或请求被拒绝，请核对后重试。',
      EngineFailure(code: 'missing') => '未找到消息引擎，请检查安装包。',
      EngineFailure(code: 'config') => '应用配置有误，请检查应用凭据和账号。',
      EngineFailure(code: 'network') => '连接失败，请检查网络与代理。',
      EngineFailure(code: 'proxy') => '无法连接代理，请检查代理软件和端口。',
      EngineFailure(code: 'auth') => '登录已失效，请重新扫码。',
      EngineFailure(code: 'contacts') => '无法获取联系人，请重试。',
      EngineFailure(code: 'cancelled') => '操作已取消。',
      TimeoutException() => '等待超时，请稍后重试。',
      _ => fallback,
    };
    _changed();
  }

  Future<T> _action<T>(
    Future<T> Function() job, {
    String failure = '操作失败，请检查本机设置后重试。',
  }) async {
    issue = '';
    try {
      final result = await job();
      _changed();
      return result;
    } catch (e) {
      _report(e, failure);
      throw const EngineFailure('action');
    }
  }

  Future<Packet?> _resolve(ProxyConfig value) async {
    if (value.mode == ProxyMode.direct) return null;
    if (value.mode == ProxyMode.automatic) {
      try {
        return await _detectProxy();
      } catch (_) {
        throw const EngineFailure('proxy');
      }
    }
    if (!RegExp(r'^[a-zA-Z0-9.:\-_]{1,255}$').hasMatch(value.host) ||
        value.port < 1 ||
        value.port > 65535) {
      throw const EngineFailure('proxy');
    }
    return {
      'proxy_type': value.mode.name,
      'addr': value.host,
      'port': value.port,
    };
  }

  @override
  Future<void> testProxy(ProxyConfig value) => _action(() async {
    if (_keys == null) throw const EngineFailure('config');
    await _tasks.execute({
      'cmd': 'probe',
      ..._keys!.fields,
      'proxy': await _resolve(value),
    }, 'probed');
    _note = '代理连接正常';
  }, failure: '代理测试失败，请检查代理软件和端口。');

  @override
  Future<void> saveProxy(ProxyConfig value) => _action(
    () => _lifecycle.run(() async {
      final route = await _resolve(value);
      await _repository.writeProxy(value);
      proxy = value;
      if (running) {
        await _start(resolved: (route: route));
      } else if (phase == BridgePhase.login) {
        await _beginLogin(resolved: (route: route));
      }
    }),
  );

  @override
  Future<void> saveProtection(GuardConfig value) => _action(
    () => _lifecycle.run(() async {
      if (!const [15, 30, 60, 120].contains(value.delay)) {
        throw const FormatException();
      }
      final account = _account;
      if (account == null) throw const EngineFailure('auth');
      // Commit the opt-in before permitting any alert or shared proxy write.
      await _writes.run(() async {
        final proposed = Preferences.fromJson(_prefs.toJson())..guard = value;
        await _repository.writeState(account.session.id, proposed);
        _prefs.guard = value;
      });
      _configure();
      if (!value.group) await _tasks.cancel('alert');
      if (value.desktop) await _permission();
    }),
  );

  @override
  Future<void> setFilterMuted(bool value) => _action(
    () => _lifecycle.run(() async {
      if (_prefs.muted == value) return;
      final resume = running;
      // An old worker must never continue sending under a less strict policy.
      if (resume) await _stop();
      _prefs.muted = value;
      try {
        await _persist();
      } catch (_) {
        _prefs.muted = !value;
        rethrow;
      }
      if (resume) await _start();
    }),
  );

  @override
  Future<void> setKeepAwake(bool value) => _action(() async {
    if (running) await _desktop.setAwake(value);
    _prefs.awake = value;
    await _persist();
  }, failure: '未能更改防休眠设置，请检查系统权限。');

  @override
  Future<void> setLaunchOnLogin(bool value) => _action(() async {
    await _desktop.setAutoStart(value);
    launchOnLogin = await _desktop.getAutoStart();
    if (launchOnLogin != value) throw StateError('login');
  }, failure: '无法更改登录启动设置，请检查系统权限。');

  @override
  Future<void> clearLogs() => _action(() async {
    _prefs.logs.clear();
    await _persist();
  });

  @override
  Future<void> refreshLogin() => _action(() => _lifecycle.run(_beginLogin));
  @override
  Future<void> submitPassword(String value) => _action(() async {
    if (!needsPassword || value.isEmpty || passwordPending) {
      throw const EngineFailure('password');
    }
    passwordPending = true;
    _note = '正在验证密码…';
    _changed();
    _passwordTimer = Timer(const Duration(seconds: 60), () {
      _passwordFinished();
      needsPassword = false;
      unawaited(_channel.stop());
      issue = '验证超时，请重新获取登录二维码。';
      _changed();
    });
    try {
      await _channel.send({'cmd': 'password', 'password': value});
    } catch (_) {
      _passwordFinished();
      rethrow;
    }
  }, failure: '无法提交密码，请重新扫码。');
  @override
  Future<void> logout() => _action(
    () => _lifecycle.run(() async {
      _loggingOut = true;
      try {
        await _logout();
      } finally {
        _loggingOut = false;
      }
    }),
    failure: '注销未确认，已保留登录信息，请检查网络后重试。',
  );
  @override
  Future<void> saveWebhook(String value) =>
      _action(() => _lifecycle.run(() => _setHook(value.trim())));
  @override
  Future<void> testWebhook(String value) =>
      _action(() => _testHook(value.trim()), failure: '测试发送失败，请检查机器人和网络。');
  @override
  Future<void> saveFavorites(Set<int> ids) =>
      _action(() => _lifecycle.run(() => _setFavorites(ids)));
  @override
  Future<List<Contact>> loadContacts() =>
      _action(_fetchContacts, failure: '无法获取联系人，请稍后重试。');
  @override
  Future<void> start() =>
      _action(() => _lifecycle.run(_start), failure: '无法启动，请检查消息引擎和网络配置。');
  @override
  Future<void> stop() => _action(() => _lifecycle.run(_stop));
  @override
  Future<void> quit() => _exit();

  Future<void> shutdown() async {
    _closing = true;
    _passwordFinished();
    _guard.stop();
    _proxyTimer?.cancel();
    _dayTimer?.cancel();
    _contacts?.cancel();
    await Future.wait([_tasks.cancelAll(), _pauseWorker()]);
    await _lifecycle.run(() async {
      await _stop(preserveIntent: true);
      await _writes.idle;
    });
  }

  @override
  void dispose() {
    _closing = true;
    _passwordFinished();
    _proxyTimer?.cancel();
    _dayTimer?.cancel();
    _guard.removeListener(_changed);
    _guard.dispose();
    super.dispose();
  }
}
