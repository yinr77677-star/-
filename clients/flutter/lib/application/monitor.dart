part of 'bridge_view_model.dart';

extension _MonitorFlow on BridgeViewModel {
  void _configure() => _guard.configure(
    autoSwitch: protection.switchNode,
    localAlerts: protection.desktop,
    groupAlerts: protection.group,
    threshold: protection.delay,
  );

  Future<void> _permission() async {
    try {
      await _desktop.requestNotificationPermission();
    } catch (_) {
      _record('系统通知未启用，请检查通知权限', error: true);
    }
  }

  Future<bool> _alert(Packet command) async {
    if (_closing || !protection.group || webhook.isEmpty) return false;
    try {
      await _tasks.execute(
        {...command, 'webhook': webhook},
        'alerted',
        seconds: 19,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _pauseWorker() async {
    _contacts?.cancel();
    _contacts = null;
    await _channel.stop();
  }

  Future<void> _restartWorker() async {
    final account = _account;
    if (_closing || !running || account == null) return;
    _status = BridgeStatus.connecting;
    _changed();
    await _channel.start(
      {
        'cmd': 'run',
        ..._keys!.fields,
        ...account.session.credentials,
        'webhook': webhook,
        'proxy': _route,
        'filter_muted': filterMuted,
        'favorite_ids': favorites.toList(),
      },
      _monitorEvent,
      () {
        if (!running || _closing) return;
        _contacts?.cancel();
        _guard.workerExited();
      },
    );
  }

  // Detect a changed system endpoint even while the old worker is retrying.
  // Never turn a failed lookup into an accidental direct connection.
  Future<void> _checkProxy(Timer timer) async {
    if (_checkingProxy || !timer.isActive || !running || _closing) return;
    _checkingProxy = true;
    try {
      final next = await _resolve(proxy);
      if (!timer.isActive || mapEquals(_route, next)) return;
      await _lifecycle.run(() async {
        if (!timer.isActive || _closing || !running) return;
        _route = next;
        _guard.updateRoute(next);
        _record('系统代理已变更，正在重新连接');
        await _pauseWorker();
        try {
          await _restartWorker();
        } catch (_) {
          _guard.workerExited();
        }
      });
    } catch (_) {
      if (timer.isActive && !_closing && issue.isEmpty) {
        issue = '无法识别系统代理，请检查代理设置。';
        _changed();
      }
    } finally {
      _checkingProxy = false;
    }
  }

  Future<void> _start({({Packet? route})? resolved}) async {
    if (_closing ||
        _account == null ||
        _keys == null ||
        !BridgeRepository.validHook(webhook) ||
        (phase != BridgePhase.panel && phase != BridgePhase.scope)) {
      throw const EngineFailure('config');
    }
    if (running) await _stop();
    final route = resolved == null ? await _resolve(proxy) : resolved.route;
    if (_closing) return;
    await _pauseWorker();
    _route = route;
    _prefs.confirmed = true;
    _prefs.resume = true;
    phase = BridgePhase.panel;
    _status = BridgeStatus.connecting;
    running = true;
    _note = '正在连接…';
    _configure();
    try {
      await _persist();
      if (keepAwake) {
        try {
          await _desktop.setAwake(true);
        } catch (_) {
          _record('防休眠未生效，请检查系统电源策略', error: true);
        }
      }
      if (protection.desktop) unawaited(_permission());
      _guard.start(proxy: route);
      await _restartWorker();
      if (running && !_closing && proxy.mode == ProxyMode.automatic) {
        _proxyTimer = Timer.periodic(proxyRefreshInterval, _checkProxy);
      }
      _record('开始消息提醒');
    } catch (_) {
      await _stop();
      rethrow;
    }
  }

  Future<void> _stop({bool preserveIntent = false}) async {
    final wasRunning = running;
    _proxyTimer?.cancel();
    running = false;
    _status = BridgeStatus.stopped;
    _guard.stop();
    _note = '已停止提醒';
    if (!preserveIntent) _prefs.resume = false;
    _changed();
    try {
      await Future.wait([_pauseWorker(), _tasks.cancelAll()]);
    } finally {
      try {
        await _desktop.setAwake(false);
      } catch (_) {
        _record('请检查系统休眠设置', error: true);
      }
      if (wasRunning && !preserveIntent) _prefs.record('停止消息提醒');
      await _persist();
    }
  }

  void _monitorEvent(Packet packet) {
    if (!running || _closing) return;
    switch (packet['event']) {
      case 'online':
        if (packet['user_id'] != _account?.session.id) {
          _terminal('config');
          return;
        }
        _status = BridgeStatus.online;
        issue = '';
        _note = '消息提醒运行中';
        _guard.onEvent(packet);
        _record('已连接');
      case 'heartbeat':
        if (_status != BridgeStatus.online) return;
        _guard.onEvent(packet);
      case 'retry':
        _contacts?.cancel();
        _status = BridgeStatus.retrying;
        _guard.onEvent(packet);
      case 'delivery':
        _guard.onEvent(packet);
        final now = DateTime.now();
        _prefs.rollover(now);
        if (packet['ok'] == true) {
          _prefs.delivered++;
          _prefs.lastDelivery = now;
          _record('消息提醒已送达');
        } else {
          _prefs.failed++;
          final detail = switch (packet['reason']) {
            'rejected' => '机器人拒收，请检查 Webhook',
            'timeout' => '请求超时，不重复投递',
            'flood' => '请求过于频繁',
            'lookupTimeout' => '无法及时确认会话状态',
            'telegram' => '无法确认消息状态',
            _ => '请检查网络与机器人设置',
          };
          _record('消息提醒发送失败', detail: detail, error: true);
        }
      case 'contacts':
      case 'contacts_error':
        _contacts?.accept(packet);
      case 'error':
        _terminal(packet['code'] as String? ?? 'other');
    }
    _changed();
  }

  void _terminal(String code) {
    final expired = code == 'auth';
    _proxyTimer?.cancel();
    running = false;
    _prefs.resume = false;
    _status = BridgeStatus.failed;
    _guard.terminal(auth: expired);
    _record(expired ? '登录状态失效' : '消息引擎停止', error: true);
    _report(EngineFailure(code), '消息引擎停止，请检查设置后重试。');
    unawaited(
      _lifecycle
          .run(() async {
            await _pauseWorker();
            try {
              await _desktop.setAwake(false);
            } catch (_) {
              _record('请检查系统休眠设置', error: true);
            }
            await _persist();
            if (expired && _account != null) {
              await _forget();
              await _beginLogin();
            }
          })
          .catchError((Object e) => _report(e, '请检查本机设置后重新登录。')),
    );
  }
}
