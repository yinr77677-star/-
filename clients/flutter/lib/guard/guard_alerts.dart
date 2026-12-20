import 'dart:async';

enum GuardKind { down, up, summary, flood, service, webhook, auth }

typedef LocalNotice = Future<void> Function(String title, String body);
typedef GroupAlert = Future<bool> Function(Map<String, dynamic> command);

/// Fixed templates and one ordered queue, separate from message delivery.
final class GuardAlerts {
  GuardAlerts(this._local, this._group, this._log);

  final LocalNotice _local;
  final GroupAlert _group;
  final void Function(String) _log;
  Future<void> _pending = Future<void>.value();
  int _generation = 0;

  void cancel() {
    _generation++;
    _pending = Future<void>.value();
  }

  void send(
    GuardKind kind, {
    required bool local,
    required bool group,
    int seconds = 0,
    int? ms,
    bool switched = false,
    bool auto = false,
    bool missing = false,
    bool Function()? summaryRequired,
    void Function()? onFailure,
  }) {
    final downHint = missing
        ? '请打开 Clash Verge，检查规则模式和本机端口。'
        : auto
        ? '正在尝试切换节点。'
        : '正在尝试重新连接。';
    final switchedHint = switched ? '已自动切换节点。' : '';
    final delay = ms != null ? '延迟 $ms ms。' : '';
    final (title, body) = switch (kind) {
      GuardKind.down => ('消息桥连接中断', 'Telegram 已断开 $seconds 秒。$downHint'),
      GuardKind.up || GuardKind.summary => (
        '消息桥已恢复',
        '$switchedHint中断 $seconds 秒后已恢复提醒。$delay',
      ),
      GuardKind.auth => ('Telegram 登录已失效', '请打开消息桥重新扫码登录。'),
      GuardKind.flood => ('Telegram 请求受限', 'Telegram 要求稍后重试，已暂停切换节点。'),
      GuardKind.webhook => ('企业微信提醒异常', '请在运行日志中核对企业微信的响应和机器人地址。'),
      GuardKind.service => ('消息桥服务异常', '提醒服务暂时不可用，请打开运行日志查看。'),
    };
    final generation = _generation;
    if (local) {
      unawaited(
        Future.sync(() => _local(title, body)).catchError((Object _) {
          if (generation == _generation) _log('无法发送系统通知，请检查通知权限');
        }),
      );
    }
    if (!group || kind == GuardKind.webhook) return;
    _pending = _pending.then((_) async {
      if (generation != _generation) return;
      final effective = summaryRequired?.call() == true
          ? GuardKind.summary
          : kind;
      var sent = false;
      try {
        sent = await _group({
          'cmd': 'alert',
          'kind': effective.name,
          'duration': seconds,
          'switched': switched,
          'auto': auto,
          'ms': ?ms,
        });
      } on Object {
        // Do not expose the webhook, session, network error or response body.
      }
      if (generation != _generation) return;
      if (!sent) onFailure?.call();
      _log(sent ? '群运行通知已送达' : '群运行通知发送失败');
    });
  }
}
