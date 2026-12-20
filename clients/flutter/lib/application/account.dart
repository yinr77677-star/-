part of 'bridge_view_model.dart';

extension _AccountFlow on BridgeViewModel {
  Future<void> _beginLogin({({Packet? route})? resolved}) async {
    if (_keys == null || _account != null || _closing) return;
    _passwordFinished();
    phase = BridgePhase.login;
    _status = BridgeStatus.stopped;
    qrUrl = null;
    needsPassword = false;
    _note = '正在获取登录二维码…';
    _changed();
    await _channel.stop();
    final proxy = resolved == null
        ? await _resolve(this.proxy)
        : resolved.route;
    if (_closing) return;
    await _channel.start(
      {'cmd': 'login', ..._keys!.fields, 'proxy': proxy},
      _loginEvent,
      () {
        qrUrl = null;
        needsPassword = false;
        _passwordFinished();
        issue = '登录连接已关闭，请重新获取二维码。';
        _changed();
      },
    );
  }

  void _loginEvent(Packet packet) {
    if (phase != BridgePhase.login || _closing) return;
    _passwordFinished();
    switch (packet['event']) {
      case 'qr':
        final url = packet['url'];
        if (url is! String ||
            !url.startsWith('tg://login?token=') ||
            url.length > 2048) {
          return;
        }
        qrUrl = url;
        needsPassword = false;
        issue = '';
        _note = '打开手机 Telegram 扫码登录';
      case 'password':
        qrUrl = null;
        needsPassword = true;
        _note = '请输入两步验证密码';
        issue = packet['invalid'] == true ? '密码不正确，请重新输入。' : '';
      case 'authorized':
        qrUrl = null;
        needsPassword = false;
        final user = Session.parse(packet);
        unawaited(_channel.stop());
        unawaited(
          _lifecycle.run(() async {
            if (_closing || user == null || _account != null) return;
            final data = AccountData(user);
            try {
              await _repository.save(data);
              await _activate(data);
              _note = '登录成功';
              _record('登录成功');
            } catch (_) {
              phase = BridgePhase.setup;
              issue = '登录无法安全保存，请解锁系统安全存储后重试。';
            }
            _changed();
          }),
        );
      case 'error':
        qrUrl = null;
        needsPassword = false;
        unawaited(_channel.stop());
        _report(
          EngineFailure(packet['code'] as String? ?? 'other'),
          '无法登录，请检查网络和代理后重试。',
        );
    }
    _changed();
  }

  Future<void> _setHook(String value) async {
    if (!BridgeRepository.validHook(value)) {
      throw const EngineFailure('webhook');
    }
    final updated = _account!.copyWith(hook: value);
    await _tasks.cancel('test');
    await _tasks.cancel('alert');
    final restart = running;
    if (restart) await _stop();
    await _repository.save(updated);
    _account = updated;
    phase = _prefs.confirmed ? BridgePhase.panel : BridgePhase.scope;
    _record('机器人设置已保存');
    if (restart) await _start();
  }

  Future<void> _testHook(String value) async {
    if (!BridgeRepository.validHook(value)) {
      throw const EngineFailure('webhook');
    }
    try {
      await _tasks.execute(
        {'cmd': 'test', 'webhook': value},
        'tested',
        seconds: 19,
      );
      _note = '测试提醒发送成功';
      _record(_note);
    } catch (_) {
      _record('机器人测试失败', error: true);
      rethrow;
    }
  }

  Future<List<Contact>> _fetchContacts() async {
    final account = _account;
    if (_closing || _loggingOut || account == null || _contacts != null) {
      throw const EngineFailure('contacts');
    }
    final request = ContactRequest(account.session.id, ++_nextRequest);
    _contacts = request;
    final result = request.response.timeout(const Duration(seconds: 30));
    // Attach a handler before awaiting any I/O so a concurrent stop can safely
    // complete the request with an error.
    unawaited(result.then<void>((_) {}, onError: (Object _) {}));
    final paused = !running;
    try {
      final command = <String, dynamic>{
        'cmd': 'contacts',
        'request_id': request.request,
      };
      if (paused) {
        final route = await _resolve(proxy);
        if (_contacts != request || _account != account || running) {
          throw const EngineFailure('cancelled');
        }
        await _channel.start(
          {
            ...command,
            ..._keys!.fields,
            ...account.session.credentials,
            'proxy': route,
          },
          request.accept,
          request.cancel,
        );
      } else {
        await _channel.send(command);
      }
      return await result;
    } finally {
      if (_contacts == request) {
        _contacts = null;
        if (paused && !running) await _channel.stop();
      }
    }
  }

  Future<void> _setFavorites(Set<int> ids) async {
    if (ids.length > 2000 ||
        ids.any((id) => id <= 0 || id == _account!.session.id)) {
      throw const EngineFailure('contacts');
    }
    final updated = _account!.copyWith(favorites: ids);
    await _repository.save(updated);
    _account = updated;
    if (running) {
      try {
        await _channel.send({
          'cmd': 'set_favorites',
          'favorite_ids': ids.toList(),
        });
      } catch (_) {
        await _start();
      }
    }
    _record('特别关注已更新');
  }

  Future<void> _logout() async {
    final profile = _account;
    if (profile == null) return;
    await _stop();
    final route = await _resolve(proxy);
    if (_closing) return;
    try {
      await _tasks.execute(
        {
          'cmd': 'logout',
          ..._keys!.fields,
          ...profile.session.credentials,
          'proxy': route,
        },
        'logged_out',
        seconds: 100,
      );
    } on EngineFailure catch (e) {
      if (e.code != 'auth') rethrow;
    }
    await _forget();
    await _beginLogin();
  }

  Future<void> _forget() async {
    await _pauseWorker();
    _dayTimer?.cancel();
    await _writes.idle;
    await _repository.forget(_account!.session.id);
    _account = null;
    _prefs = Preferences();
    _note = '';
    _status = BridgeStatus.stopped;
    qrUrl = null;
    needsPassword = false;
    _passwordFinished();
    phase = BridgePhase.login;
    _changed();
  }
}
