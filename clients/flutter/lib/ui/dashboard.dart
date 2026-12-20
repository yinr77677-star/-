import 'package:material_ui/material_ui.dart';

import 'bridge_scene.dart';
import 'common.dart';
import 'contacts.dart';
import 'contract.dart';
import 'journal.dart';
import 'settings.dart';

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});

  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with ViewAction {
  Future<void> _logout() async {
    if (await confirmLogout(context) && mounted) {
      await perform(context.actions.logout);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.presenter;
    final warning = error.isNotEmpty ? error : vm.issue;
    final compact = MediaQuery.sizeOf(context).width < 700;
    final shortcuts = Wrap(
      spacing: 7,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          icon: Icon(
            vm.favorites.isEmpty
                ? Icons.star_border_rounded
                : Icons.star_rounded,
            size: 19,
            color: vm.favorites.isEmpty ? null : const Color(0xffda900c),
          ),
          label: const Text('特别关注'),
          onPressed: () => showContacts(context),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.receipt_long_outlined, size: 18),
          label: const Text('运行日志'),
          onPressed: () => showJournal(context),
        ),
      ],
    );
    final connections = _Card(
      title: '连接',
      children: [
        _ConnectionRow(
          Icons.send_outlined,
          'Telegram',
          '切换账号',
          busy ? null : _logout,
        ),
        _ConnectionRow(
          Icons.forum_outlined,
          '企业微信',
          vm.webhook.isEmpty ? '未配置' : '已配置',
          () => showWebhook(context),
        ),
        _ConnectionRow(
          Icons.public_rounded,
          '代理设置',
          formatProxy(vm.proxy),
          () => showProxy(context),
        ),
      ],
    );
    final options = _Card(
      title: '偏好设置',
      children: [
        PreferenceRow(
          '登录系统后自动启动',
          vm.launchOnLogin,
          busy ? null : (v) => perform(() => vm.setLaunchOnLogin(v)),
        ),
        PreferenceRow(
          '提醒期间防止休眠',
          vm.keepAwake,
          busy ? null : (v) => perform(() => vm.setKeepAwake(v)),
        ),
        PreferenceRow(
          '跳过免打扰对话',
          vm.filterMuted,
          busy ? null : (v) => perform(() => vm.setFilterMuted(v)),
        ),
      ],
    );

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          vertical: 20,
          horizontal: compact ? 14 : 27,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1024),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Brand(small: compact),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: busy ? null : _logout,
                        style: TextButton.styleFrom(
                          foregroundColor: context.colors.onSurfaceVariant,
                        ),
                        icon: const Icon(
                          Icons.account_circle_outlined,
                          size: 20,
                        ),
                        label: Text(
                          vm.accountName.isEmpty ? '切换账号' : vm.accountName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  if (!compact) ...[const SizedBox(width: 12), shortcuts],
                  const AppMenu(),
                ],
              ),
              if (compact) ...[const SizedBox(height: 12), shortcuts],
              const SizedBox(height: 17),
              _Overview(
                onStartStop: busy
                    ? null
                    : () => perform(vm.running ? vm.stop : vm.start),
                onReconnect: busy ? null : () => perform(vm.start),
              ),
              const SizedBox(height: 14),
              const _Statistics(),
              const SizedBox(height: 14),
              if (compact) ...[
                connections,
                const SizedBox(height: 14),
                options,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: connections),
                    const SizedBox(width: 14),
                    Expanded(child: options),
                  ],
                ),
              const SizedBox(height: 10),
              if (warning.isNotEmpty) ...[
                Row(
                  children: [
                    Expanded(child: MessageLine(warning)),
                    TextButton(
                      onPressed: () => showJournal(context, issuesOnly: true),
                      child: const Text('查看日志'),
                    ),
                  ],
                ),
              ] else
                MessageLine(
                  vm.note.isNotEmpty
                      ? vm.note
                      : '🔔 普通消息　 ⭐ 特别关注　 ·  均不显示姓名或正文',
                  mood: MessageMood.info,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({required this.onStartStop, required this.onReconnect});

  final VoidCallback? onStartStop;
  final VoidCallback? onReconnect;

  @override
  Widget build(BuildContext context) {
    final vm = context.presenter;
    final colors = context.colors;
    final (title, accent) = switch (vm.status) {
      BridgeStatus.stopped => ('已停止', colors.onSurfaceVariant),
      BridgeStatus.connecting => ('连接中', colors.primary),
      BridgeStatus.online => ('提醒中', colors.secondary),
      BridgeStatus.retrying => ('正在重连', const Color(0xffd4830e)),
      BridgeStatus.failed => ('连接失败', colors.error),
    };
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 23,
              height: 23,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .14),
                shape: BoxShape.circle,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                title,
                style: context.type.titleLarge!.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        Text(
          vm.running
              ? vm.keepAwake
                    ? '提醒期间允许熄屏，保持联网即可。'
                    : '请保持电脑联网并避免系统休眠。'
              : '开始后，仅向群内发送隐私提醒。',
          style: context.secondaryText,
        ),
      ],
    );
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (vm.running)
          TextButton.icon(
            onPressed: onReconnect,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('重新连接'),
          ),
        FilledButton.icon(
          onPressed: onStartStop,
          icon: Icon(
            vm.running ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: 19,
          ),
          label: Text(vm.running ? '停止提醒' : '开始提醒'),
        ),
      ],
    );
    final node = vm.node.trim().isEmpty ? '—' : vm.node;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          colors: [
            Color.alphaBlend(
              colors.secondary.withValues(alpha: .11),
              colors.surface,
            ),
            Color.alphaBlend(
              colors.primary.withValues(alpha: .1),
              colors.surface,
            ),
          ],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, area) {
          final wide = area.maxWidth >= 620;
          return Stack(
            children: [
              if (area.maxWidth >= 790)
                Positioned.fill(
                  left: 295,
                  right: 265,
                  bottom: 44,
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: _fade,
                    child: BridgeScene(mini: true),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide)
                      Row(
                        children: [
                          Expanded(child: summary),
                          buttons,
                        ],
                      )
                    else ...[
                      summary,
                      const SizedBox(height: 10),
                      buttons,
                    ],
                    const SizedBox(height: 15),
                    Divider(color: colors.onSurface.withValues(alpha: .10)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 16,
                      runSpacing: 3,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: area.maxWidth >= 860 ? 265 : 175,
                          ),
                          child: Text(
                            '节点  $node',
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: context.type.bodySmall,
                          ),
                        ),
                        Text(
                          'Telegram 延迟  ${vm.latencyMs == null ? "—" : "${vm.latencyMs} ms"}',
                          style: context.type.bodySmall,
                        ),
                        Text(
                          '最近检查  ${formatTime(vm.lastCheck)}',
                          style: context.type.bodySmall,
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.shield_outlined, size: 17),
                          label: const Text('连接保护'),
                          onPressed: () => showProtection(context),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static Shader _fade(Rect area) => const LinearGradient(
    colors: [
      Colors.transparent,
      Colors.black,
      Colors.black,
      Colors.transparent,
    ],
    stops: [0, .22, .78, 1],
  ).createShader(area);
}

class _Statistics extends StatelessWidget {
  const _Statistics();

  @override
  Widget build(BuildContext context) {
    final vm = context.presenter;
    final compact = MediaQuery.sizeOf(context).width < 580;
    Widget metric(
      String title,
      String value,
      IconData icon,
      Color color, {
      VoidCallback? onTap,
    }) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: 15,
              horizontal: compact ? 9 : 21,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 17, color: color),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        title,
                        style: context.type.bodySmall!.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (onTap != null && !compact)
                      const Icon(Icons.chevron_right_rounded, size: 16),
                  ],
                ),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    value,
                    style: context.type.headlineSmall!.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    const separator = SizedBox(height: 46, child: VerticalDivider());
    return Material(
      color: context.colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(color: context.colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          metric(
            '今日提醒',
            vm.delivered.toString(),
            Icons.check_circle_rounded,
            context.colors.secondary,
          ),
          separator,
          metric(
            '今日失败',
            vm.failed.toString(),
            Icons.error_rounded,
            const Color(0xffdf8b2f),
            onTap: () => showJournal(context, issuesOnly: true),
          ),
          separator,
          metric(
            '最近送达',
            formatTime(vm.lastDelivery),
            Icons.schedule_rounded,
            context.colors.primary,
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(color: context.colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(19, 17, 19, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: context.type.titleMedium!.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 5),
            for (final (index, child) in children.indexed) ...[
              if (index > 0) const Divider(),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 46),
                child: child,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow(this.icon, this.title, this.value, this.onTap);
  final IconData icon;
  final String title;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Row(
        children: [
          Icon(icon, color: context.colors.primary, size: 18),
          const SizedBox(width: 9),
          Text(title),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: context.secondaryText.copyWith(fontSize: 13),
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            color: context.colors.onSurfaceVariant,
            size: 18,
          ),
        ],
      ),
    );
  }
}
