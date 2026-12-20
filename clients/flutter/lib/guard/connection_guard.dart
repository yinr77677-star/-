import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'guard_alerts.dart';
import 'mihomo_controller.dart';

export 'mihomo_controller.dart';

final class _Incident {
  _Incident(this.started);
  final int started;
  bool warned = false;
  bool summary = false;
  bool manual = false;
  bool switched = false;
  int nextRound = 0;
  int cursor = 0;
  NodeSnapshot? original;
}

/// Owns the monitoring session, not the Telegram credentials. The owner must
/// discard events from previous workers before forwarding a packet here.
final class ConnectionGuard extends ChangeNotifier {
  ConnectionGuard({
    required ProxyController controller,
    required Future<void> Function() pause,
    required Future<void> Function() restart,
    required void Function(String message) log,
    required LocalNotice notify,
    required GroupAlert alert,
    Future<bool> Function()? hasNetwork,
    int Function()? nowSeconds,
    this.automatic = true,
  }) : _controller = controller,
       _pause = pause,
       _restart = restart,
       _log = log,
       _alerts = GuardAlerts(notify, alert, log),
       _network = hasNetwork ?? _hasNetwork,
       _clock = nowSeconds ?? _monotonicClock();

  static int Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed.inSeconds;
  }

  static Future<bool> _hasNetwork() async {
    // Check adapter state only. Do not send a separate connectivity probe.
    final interfaces = await NetworkInterface.list();
    return interfaces.any((adapter) {
      if (RegExp(
        r'^(utun|tun|tap|awdl|llw|veth|docker|bridge|vmnet|virbr|vboxnet)\d*$',
        caseSensitive: false,
      ).hasMatch(adapter.name)) {
        return false;
      }
      return adapter.addresses.any((a) => !a.isLoopback && !a.isLinkLocal);
    });
  }

  final ProxyController _controller;
  final Future<void> Function() _pause;
  final Future<void> Function() _restart;
  final void Function(String) _log;
  final GuardAlerts _alerts;
  final Future<bool> Function() _network;
  final int Function() _clock;
  final bool automatic;

  String _node = '未识别';
  int? _latency;
  DateTime? _checked;
  int _severity = 0;
  String _status = '';
  bool _active = false;

  String get nodeName => _node;
  int? get latencyMs => _latency;
  DateTime? get lastCheck => _checked;
  int get severity => _severity;
  String get status => _status;
  bool get active => _active;

  bool _switch = false;
  bool _local = true;
  bool _group = false;
  int _threshold = 30;

  Timer? _timer;
  int? _port;
  int _lastSignal = 0;
  int _skipUntil = 0;
  int _nextProbe = 0;
  int _nextLookup = 0;
  int _generation = 0;
  int _epoch = 0;
  int _lookupId = 0;
  int _crashes = 0;
  int? _retryAt;
  bool _offline = false;
  bool _probing = false;
  bool _looking = false;
  bool _switching = false;
  bool _paused = false;
  bool _deliveryFailed = false;
  String? _suspended;
  NodeSnapshot? _seen;
  _Incident? _incident;
  Completer<void>? _verification;
  Timer? _deadline;

  void configure({
    required bool autoSwitch,
    required bool localAlerts,
    required bool groupAlerts,
    required int threshold,
  }) {
    if (_group && !groupAlerts) _alerts.cancel();
    _local = localAlerts;
    _group = groupAlerts;
    _threshold = const [15, 30, 60, 120].contains(threshold) ? threshold : 30;
    if (_switch == autoSwitch) return;
    _switch = autoSwitch;
    if (!_active) return;
    if (!_switch) {
      _cancelRound();
      if (_incident != null) _show(1, '正在重连，已关闭自动切换');
    } else {
      _incident?.nextRound = 0;
    }
  }

  void start({Map<String, dynamic>? proxy}) {
    stop();
    _setRoute(proxy);
    _active = true;
    _lastSignal = _clock();
    if (automatic) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    }
    tick();
  }

  /// Invalidate work targeting the previous controller. Keep the original
  /// incident and warning state so a proxy change cannot duplicate alerts.
  void updateRoute(Map<String, dynamic>? proxy) {
    if (!_active) return;
    _paused = false;
    _cancelRound();
    _seen = null;
    _incident?.original = null;
    _incident?.switched = false;
    _incident?.nextRound = _clock() + 15;
    _lastSignal = _clock();
    _nextLookup = 0;
    _latency = null;
    _node = '未识别';
    _retryAt = null;
    _setRoute(proxy);
  }

  void _setRoute(Map<String, dynamic>? proxy) {
    _port = null;
    final host = proxy?['addr'];
    final port = proxy?['port'];
    if (host is String &&
        const ['127.0.0.1', '::1', 'localhost'].contains(host.toLowerCase()) &&
        port is int &&
        port > 0 &&
        port <= 65535) {
      _port = port;
    }
  }

  void stop() {
    _generation++;
    _active = false;
    _timer?.cancel();
    _timer = null;
    _cancelRound();
    _alerts.cancel();
    _incident = null;
    _seen = null;
    _suspended = null;
    _deliveryFailed = false;
    _offline = false;
    _probing = false;
    _port = null;
    _crashes = 0;
    _retryAt = null;
    _skipUntil = 0;
    _nextLookup = 0;
    _nextProbe = 0;
    _checked = null;
    _latency = null;
    _node = '未识别';
    _show(0, '');
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }

  void _show(int severity, String status) {
    _severity = severity;
    _status = status;
    notifyListeners();
  }

  void _announce(GuardKind kind, {_Incident? incident, int seconds = 0}) {
    final missing = _switch && !_offline && (_port == null || _node == '未识别');
    _alerts.send(
      kind,
      local: _local,
      group: _group && !_offline,
      seconds: seconds,
      switched: incident?.switched ?? false,
      auto: _switch && !_offline && !missing && incident?.manual != true,
      missing: missing,
      ms: _latency,
      onFailure: kind == GuardKind.down ? () => incident?.summary = true : null,
      summaryRequired: kind == GuardKind.up
          ? () => incident?.summary == true
          : null,
    );
  }

  void onEvent(Map<String, dynamic> packet) {
    if (!_active || _paused) return;
    switch (packet['event']) {
      case 'online':
      case 'heartbeat':
        // A candidate requires a fresh account-verified get_me, never a ping.
        if (_verification != null && packet['event'] != 'online') return;
        _healthy(packet['ms']);
      case 'retry':
        final delay = packet['seconds'];
        _lastSignal = _clock();
        _skipUntil = _lastSignal + (delay is int && delay > 0 ? delay : 0);
        final reason = packet['reason'];
        if (reason == 'network' || reason == 'proxy') {
          _lost();
        } else {
          _suspend(reason is String ? reason : 'service');
        }
      case 'delivery':
        if (packet['ok'] == true) {
          _deliveryFailed = false;
        } else if (!_deliveryFailed) {
          // A failed local mute lookup is not evidence that the bot is broken.
          final kind = switch (packet['reason']) {
            'flood' => GuardKind.flood,
            'http' ||
            'timeout' ||
            'tls' ||
            'dns' ||
            'wecomNetwork' ||
            'wecom' ||
            'response' ||
            'rate' ||
            'rejected' ||
            'webhook' => GuardKind.webhook,
            _ => null,
          };
          if (kind != null) {
            _deliveryFailed = true;
            _announce(kind);
          }
        }
    }
  }

  void _healthy(Object? ms) {
    _lastSignal = _clock();
    _skipUntil = 0;
    _offline = false;
    _crashes = 0;
    _retryAt = null;
    _suspended = null;
    _checked = DateTime.now();
    if (ms is int && ms >= 0 && ms <= 60000) _latency = ms;
    final incident = _incident;
    if (incident != null) {
      final duration = (_lastSignal - incident.started).clamp(0, 2147483647);
      if (incident.switched) _log('已验证备用节点');
      _log('连接已恢复，中断 $duration 秒');
      if (incident.warned) {
        _announce(GuardKind.up, incident: incident, seconds: duration);
      }
      _incident = null;
      _cancelRound();
      _nextLookup = 0;
    }
    _show(0, '');
  }

  void _lost() {
    _suspended = null;
    _lastSignal = _clock();
    _finishVerification();
    if (_incident != null) return;
    _incident = _Incident(_lastSignal);
    _latency = null;
    _nextLookup = 0;
    _nextProbe = 0;
    _log('连接中断，尝试原线路重连');
    _show(1, '连接中断，正在尝试原节点');
  }

  void _suspend(String reason) {
    if (_suspended != reason) {
      _announce(reason == 'flood' ? GuardKind.flood : GuardKind.service);
    }
    _suspended = reason;
    _latency = null;
    _cancelRound();
    _show(2, switch (reason) {
      'flood' => 'Telegram 限流，等待重试',
      'auth' => '正在重新核验 Telegram 会话',
      _ => '服务异常，已暂停切换节点',
    });
  }

  void terminal({required bool auth}) {
    if (!_active) return;
    stop();
    _announce(auth ? GuardKind.auth : GuardKind.service);
  }

  void workerExited() {
    if (!_active || _paused || _retryAt != null) return;
    final seconds = const [4, 8, 16, 32, 60][_crashes.clamp(0, 4)];
    _crashes++;
    _retryAt = _clock() + seconds;
    _suspend('service');
    _log('监听进程退出，$seconds 秒后重试');
  }

  Future<void> _relaunch() async {
    if (!_active || _paused || _offline) return;
    _retryAt = null;
    _lastSignal = _clock();
    _skipUntil = 0;
    final generation = _generation;
    try {
      await _restart();
    } on Object {
      if (_active && generation == _generation) workerExited();
    }
  }

  void network({required bool available}) {
    if (!_active || available != _offline) return;
    _offline = !available;
    if (_offline) {
      _cancelRound();
      _lost();
      _show(1, '电脑网络不可用，等待网络恢复');
    } else if (_incident != null && _suspended == null) {
      _incident!.nextRound = _clock() + 15;
      _show(1, '网络已恢复，正在验证 Telegram');
      unawaited(_relaunch());
    }
  }

  Future<void> _probe() async {
    final generation = _generation;
    _probing = true;
    try {
      final available = await _network();
      if (generation == _generation) network(available: available);
    } on Object {
      // A missing interface enumeration permission is not a network outage.
    } finally {
      if (generation == _generation) _probing = false;
    }
  }

  void tick() {
    if (!_active) return;
    final now = _clock();
    if (automatic && !_probing && now >= _nextProbe) {
      _nextProbe = now + (_incident == null ? 10 : 3);
      unawaited(_probe());
    }
    if (!_offline && !_paused) {
      final retryAt = _retryAt;
      if (retryAt != null) {
        if (now >= retryAt) unawaited(_relaunch());
      } else if (now > _lastSignal + 27 && now > _skipUntil + 27) {
        if (_suspended == null) _lost();
        unawaited(_relaunch());
      }
      if (_port != null && now >= _nextLookup && !_looking) {
        _nextLookup = now + (_incident == null ? 12 : 2);
        unawaited(_refresh(_port!));
      }
    }
    final incident = _incident;
    if (incident == null || _suspended != null) return;
    final duration = now - incident.started;
    if (duration < _threshold) return;
    if (!incident.warned) {
      incident.warned = true;
      incident.summary = _offline;
      _announce(GuardKind.down, incident: incident, seconds: duration);
    }
    if (_offline || !_switch || _port == null || incident.manual) {
      if (_severity != 2) {
        _show(
          2,
          _offline || incident.manual
              ? _status
              : !_switch
              ? '正在重连，自动切换已关闭'
              : '请打开 Clash Verge 并使用本机代理端口',
        );
      }
      return;
    }
    if (now < incident.nextRound || _switching) return;
    _switching = true;
    unawaited(_tryNodes(_port!, incident, _epoch));
  }

  Future<void> _refresh(int port) async {
    _looking = true;
    final id = ++_lookupId;
    try {
      final snapshot = await _controller.snapshot(port);
      if (id != _lookupId || !_active || _paused) return;
      if (_seen != null && _incident != null && !_seen!.matches(snapshot)) {
        _manual(snapshot);
        return;
      }
      _seen = snapshot;
      _node = snapshot.selected;
      notifyListeners();
    } on Object {
      if (id == _lookupId && _active) {
        _node = '未识别';
        notifyListeners();
      }
    } finally {
      if (id == _lookupId) _looking = false;
    }
  }

  void _manual(NodeSnapshot? actual) {
    _cancelRound();
    _incident?.manual = true;
    _incident?.original = null;
    _incident?.switched = false;
    _seen = actual;
    _node = actual?.selected ?? '未识别';
    _log('节点选择已更改，已停止自动切换');
    _show(1, '正在使用你的选择重连');
    unawaited(_relaunch());
  }

  void _finishVerification() {
    _deadline?.cancel();
    _deadline = null;
    final ticket = _verification;
    _verification = null;
    ticket?.complete();
  }

  void _cancelRound() {
    _epoch++;
    _lookupId++;
    _controller.cancel();
    _looking = false;
    _switching = false;
    _finishVerification();
    if (_paused) {
      _paused = false;
      if (_active) unawaited(_relaunch());
    }
  }

  bool _valid(int epoch) => _active && epoch == _epoch;

  Future<void> _change(
    int port,
    NodeSnapshot before,
    String target,
    _Incident incident,
    int epoch, {
    required bool restore,
  }) async {
    _paused = true;
    _looking = false;
    _lookupId++;
    try {
      await _pause();
      if (!_valid(epoch)) return;
      final actual = await _controller.select(
        port,
        before,
        target,
        restore: restore,
      );
      if (!_valid(epoch)) return;
      if (actual.revision != before.revision || actual.selected != target) {
        throw const SelectionChanged();
      }
      _seen = actual;
      _node = target;
      _nextLookup = 0;
      incident.switched = !restore;
    } finally {
      if (_valid(epoch)) _paused = false;
    }
    if (restore) {
      incident.original = null;
      _log('已恢复原节点');
      await _relaunch();
      return;
    }
    _show(1, '已切换候选节点，正在验证 Telegram');
    _log('正在验证候选节点');
    final pending = Completer<void>();
    _verification = pending;
    _deadline = Timer(const Duration(seconds: 20), _finishVerification);
    await _relaunch();
    await pending.future;
    if (_valid(epoch)) _log('候选节点验证失败');
  }

  Future<void> _tryNodes(int port, _Incident incident, int epoch) async {
    var attempts = 0;
    try {
      final source = await _controller.snapshot(port);
      if (!_valid(epoch)) return;
      if (_seen != null && !_seen!.matches(source)) {
        _manual(source);
        return;
      }
      _seen = source;
      _node = source.selected;
      if (incident.switched && incident.original != null) {
        // A preceding round lost the controller before rollback. Reconcile
        // only if the user has not changed the selection in the meantime.
        await _change(
          port,
          source,
          incident.original!.selected,
          incident,
          epoch,
          restore: true,
        );
        if (_valid(epoch)) _show(2, '已恢复原选择，60 秒后重新检测');
        return;
      }
      incident.original = source;
      final names = source.candidates;
      final offset = names.isEmpty ? 0 : incident.cursor % names.length;
      final ordered = [...names.skip(offset), ...names.take(offset)];
      for (var i = 0; i < ordered.length && attempts < 3; i += 12) {
        final batch = ordered.skip(i).take(12).toList();
        incident.cursor = (offset + i + batch.length) % names.length;
        _show(1, '正在测试备用节点 · ${i + batch.length} / ${ordered.length}');
        final tested = await _controller.testBatch(port, _seen!, batch);
        if (!_valid(epoch)) return;
        _log('本批可用节点 ${tested.length} 个');
        for (final candidate in tested) {
          if (attempts == 3) break;
          attempts++;
          await _change(
            port,
            _seen!,
            candidate,
            incident,
            epoch,
            restore: false,
          );
          if (!_valid(epoch)) return;
        }
      }
      if (incident.switched) {
        await _change(
          port,
          _seen!,
          source.selected,
          incident,
          epoch,
          restore: true,
        );
        if (!_valid(epoch)) return;
      }
      _show(2, attempts == 0 ? '没有可用节点，60 秒后重新检测' : '已恢复原选择，60 秒后重新检测');
      _log('本轮未找到可用节点');
    } on SelectionChanged {
      if (_valid(epoch)) _manual(null);
    } on Object {
      if (!_valid(epoch)) return;
      var resumed = false;
      if (incident.switched && _seen != null && incident.original != null) {
        try {
          await _change(
            port,
            _seen!,
            incident.original!.selected,
            incident,
            epoch,
            restore: true,
          );
          resumed = true;
        } on SelectionChanged {
          if (_valid(epoch)) _manual(null);
          return;
        } on Object {
          if (!_valid(epoch)) return;
          _log('未能恢复原节点，请检查 Clash Verge');
        }
      }
      if (!_valid(epoch)) return;
      if (!resumed && (incident.switched || attempts != 0)) {
        unawaited(_relaunch());
      }
      _show(
        2,
        incident.switched
            ? '未能恢复原节点，请检查 Clash Verge'
            : '请打开 Clash Verge 并核对规则模式和端口',
      );
      _log('代理控制器不可用');
    } finally {
      if (_valid(epoch)) {
        _switching = false;
        incident.nextRound = _clock() + 60;
      }
    }
  }
}
