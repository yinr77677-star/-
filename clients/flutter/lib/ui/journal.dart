import 'package:material_ui/material_ui.dart';

import 'common.dart';
import '../application/contract.dart';

Future<void> showJournal(BuildContext context, {bool issuesOnly = false}) =>
    showDialog<void>(
      context: context,
      builder: (_) => Sheet(
        title: '运行日志',
        width: 695,
        scroll: false,
        child: _Journal(issuesOnly),
      ),
    );

class _Journal extends StatefulWidget {
  const _Journal(this.issuesOnly);
  final bool issuesOnly;

  @override
  State<_Journal> createState() => _JournalState();
}

class _JournalState extends State<_Journal> with ViewAction {
  late bool issuesOnly = widget.issuesOnly;

  Future<void> _clear() async {
    final accepted = await confirm(
      context,
      title: '清空全部日志？',
      detail: '将删除本机当前账号的所有日志，包括已筛选隐藏的记录。今日统计会保留。',
      accept: '清空全部',
    );
    if (accepted && mounted) await perform(context.actions.clearLogs);
  }

  @override
  Widget build(BuildContext context) {
    final logs = context.presenter.logs;
    final issues = logs.where((row) => row.issue).toList();
    final visible = issuesOnly ? issues : logs;
    return SizedBox(
      height: 405,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text('全部 ${logs.length}'),
                selected: !issuesOnly,
                showCheckmark: false,
                onSelected: (_) => setState(() => issuesOnly = false),
              ),
              ChoiceChip(
                label: Text('仅异常 ${issues.length}'),
                selected: issuesOnly,
                showCheckmark: false,
                onSelected: (_) => setState(() => issuesOnly = true),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      issuesOnly && logs.isNotEmpty ? '最近的日志中没有异常' : '暂无运行日志',
                    ),
                  )
                : ListView.separated(
                    key: ValueKey(issuesOnly),
                    itemCount: visible.length,
                    itemBuilder: (context, i) => _LogRow(visible[i]),
                    separatorBuilder: (context, index) => const Divider(),
                  ),
          ),
          const Divider(),
          MessageLine(error),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '本机保留最近 200 条，不记录昵称、正文或凭据。',
                  style: context.type.bodySmall,
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: busy || logs.isEmpty ? null : _clear,
                label: const Text('清空日志'),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow(this.item);
  final JournalItem item;

  @override
  Widget build(BuildContext context) {
    final timestamp = Text(
      formatTime(item.time, withDay: true),
      style: context.type.bodySmall!.copyWith(
        color: context.colors.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          item.issue ? Icons.error_rounded : Icons.info_outline_rounded,
          size: 16,
          color: item.issue ? context.colors.error : context.colors.primary,
        ),
        const SizedBox(width: 7),
        Flexible(child: Text(item.title, style: context.type.labelLarge)),
      ],
    );
    final detail = SelectableText(item.detail, style: context.type.bodyMedium);
    return ColoredBox(
      color: item.issue
          ? context.colors.error.withValues(alpha: .05)
          : Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 13),
        child: LayoutBuilder(
          builder: (context, size) {
            if (size.maxWidth < 490) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 5,
                    children: [timestamp, title],
                  ),
                  const SizedBox(height: 6),
                  detail,
                ],
              );
            }
            return Row(
              children: [
                SizedBox(width: 134, child: timestamp),
                SizedBox(width: 142, child: title),
                Expanded(child: detail),
              ],
            );
          },
        ),
      ),
    );
  }
}
