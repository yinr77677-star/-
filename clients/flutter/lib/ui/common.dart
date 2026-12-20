import 'package:material_ui/material_ui.dart';

import '../application/contract.dart';

class BridgeScope extends InheritedNotifier<BridgePresenter> {
  const BridgeScope({
    super.key,
    required BridgePresenter presenter,
    required super.child,
  }) : super(notifier: presenter);
}

extension BridgeContext on BuildContext {
  BridgePresenter get presenter =>
      dependOnInheritedWidgetOfExactType<BridgeScope>()!.notifier!;
  BridgePresenter get actions =>
      getInheritedWidgetOfExactType<BridgeScope>()!.notifier!;
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get type => Theme.of(this).textTheme;
  TextStyle get secondaryText =>
      type.bodyMedium!.copyWith(color: colors.onSurfaceVariant, height: 1.55);
}

extension ProxyLabel on ProxyMode {
  String get label => switch (this) {
    ProxyMode.automatic => '自动识别',
    ProxyMode.direct => '直连',
    ProxyMode.http => 'HTTP',
    ProxyMode.socks5 => 'SOCKS5',
  };

  bool get manual => this == ProxyMode.http || this == ProxyMode.socks5;
}

String formatProxy(ProxyConfig proxy) => proxy.mode.manual
    ? '${proxy.mode.label} · ${proxy.host}:${proxy.port}'
    : proxy.mode.label;

String formatTime(DateTime? value, {bool withDay = false}) {
  if (value == null) return '—';
  final t = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final prefix = withDay ? '${two(t.month)}/${two(t.day)}  ' : '';
  return '$prefix${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// Suppresses double activation and only displays the presenter's safe error.
/// Exceptions may contain URLs, private paths, or process output.
mixin ViewAction<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String error = '';

  Future<bool> perform(
    Future<void> Function() operation, {
    bool close = false,
  }) async {
    if (busy || !mounted) return false;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await operation();
      if (!mounted) return false;
      if (close && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
      return true;
    } catch (_) {
      if (mounted) {
        final issue = context.actions.issue;
        setState(() => error = issue.isEmpty ? '操作未完成，请稍后重试。' : issue);
      }
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class Brand extends StatelessWidget {
  const Brand({super.key, this.small = false});

  final bool small;

  @override
  Widget build(BuildContext context) {
    final size = small ? 36.0 : 48.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/icon.png',
          width: size,
          height: size,
          excludeFromSemantics: true,
        ),
        const SizedBox(width: 9),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '消息桥',
              style: context.type.titleLarge!.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: small ? 17 : 21,
              ),
            ),
            if (!small)
              Text(
                'MessageBridge',
                style: context.type.labelMedium!.copyWith(
                  color: context.colors.onSurfaceVariant,
                  letterSpacing: .3,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class MessageLine extends StatelessWidget {
  const MessageLine(this.message, {super.key, this.mood = MessageMood.error});

  final String message;
  final MessageMood mood;

  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return const SizedBox.shrink();
    final (icon, color) = switch (mood) {
      MessageMood.info => (
        Icons.info_outline_rounded,
        context.colors.onSurfaceVariant,
      ),
      MessageMood.error => (Icons.error_outline_rounded, context.colors.error),
      MessageMood.success => (
        Icons.check_circle_outline_rounded,
        context.colors.secondary,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 16),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                message,
                style: TextStyle(color: color, fontSize: 13, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum MessageMood { info, success, error }

class PreferenceRow extends StatelessWidget {
  const PreferenceRow(
    this.title,
    this.value,
    this.onChanged, {
    super.key,
    this.description,
  });

  final String title;
  final String? description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      value: value,
      onChanged: onChanged,
      dense: true,
      title: Text(title, style: context.type.bodyMedium),
      subtitle: description == null
          ? null
          : Text(
              description!,
              style: context.type.bodySmall!.copyWith(
                height: 1.45,
                color: context.colors.onSurfaceVariant,
              ),
            ),
      contentPadding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
  }
}

class Sheet extends StatelessWidget {
  const Sheet({
    super.key,
    required this.title,
    required this.child,
    this.width = 490,
    this.scroll = true,
    this.trailing,
  });

  final String title;
  final Widget child;
  final double width;
  final bool scroll;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: context.colors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(21)),
      insetPadding: const EdgeInsets.all(18),
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: context.type.titleLarge!.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  ?trailing,
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Flexible(
                child: scroll ? SingleChildScrollView(child: child) : child,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SaveActions extends StatelessWidget {
  const SaveActions({
    super.key,
    this.label = '保存',
    this.before,
    required this.onSave,
  });

  final String label;
  final Widget? before;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ?before,
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: onSave, child: Text(label)),
      ],
    );
  }
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String detail,
  required String accept,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(width: 350, child: Text(detail)),
          scrollable: true,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: context.colors.error,
                foregroundColor: context.colors.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(accept),
            ),
          ],
        ),
      ) ??
      false;
}

Future<bool> confirmLogout(BuildContext context) => confirm(
  context,
  title: '退出当前账号？',
  detail: '将停止提醒，结束本机的 Telegram 登录，并移除机器人地址、特别关注、统计和日志。退出后可重新扫码切换账号。',
  accept: '退出登录',
);

class AppMenu extends StatelessWidget {
  const AppMenu({super.key});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '应用菜单',
      icon: const Icon(Icons.more_horiz_rounded),
      itemBuilder: (context) => const [
        PopupMenuItem<String>(
          enabled: false,
          child: Text('1.0.6 · Flutter 预览版'),
        ),
        PopupMenuDivider(),
        PopupMenuItem<String>(value: 'quit', child: Text('退出应用')),
      ],
      onSelected: (_) async {
        if (!await confirm(
              context,
              title: '退出消息桥？',
              detail: '退出将停止监听并保留本机登录状态。',
              accept: '退出应用',
            ) ||
            !context.mounted) {
          return;
        }
        try {
          await context.actions.quit();
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('无法退出应用，请重试。')));
          }
        }
      },
    );
  }
}
