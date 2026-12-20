import 'package:material_ui/material_ui.dart';

import 'common.dart';

Future<void> showContacts(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => const Sheet(
    title: '特别关注',
    width: 630,
    scroll: false,
    child: _ContactPicker(),
  ),
);

class _ContactPicker extends StatefulWidget {
  const _ContactPicker();

  @override
  State<_ContactPicker> createState() => _ContactPickerState();
}

class _ContactPickerState extends State<_ContactPicker> with ViewAction {
  static const _limit = 2000;
  late final selected = Set<int>.of(context.actions.favorites);
  Map<int, String> names = {};
  Set<String> duplicates = {};
  bool loading = true;
  bool loadFailed = false;
  bool selectedOnly = false;
  String query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reload();
    });
  }

  Future<void> _reload() async {
    setState(() {
      loading = true;
      loadFailed = false;
      error = '';
      names.clear();
      duplicates.clear();
    });
    try {
      final contacts = await context.actions.loadContacts();
      if (!mounted) return;
      final seen = <String>{};
      final next = {for (final row in contacts) row.id: row.name};
      setState(() {
        names = next;
        duplicates = next.values.where((name) => !seen.add(name)).toSet();
      });
    } catch (_) {
      if (mounted) setState(() => loadFailed = true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _toggle(int id, bool enabled) {
    setState(() {
      error = '';
      if (!enabled) {
        selected.remove(id);
      } else if (selected.length >= _limit) {
        error = '最多选择 $_limit 人。请先取消部分已选联系人。';
      } else {
        selected.add(id);
      }
    });
  }

  @override
  void dispose() {
    names.clear();
    duplicates.clear();
    selected.clear();
    query = '';
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = <int>{if (!selectedOnly) ...names.keys, ...selected}
        .where(
          (id) =>
              query.isEmpty ||
              (names[id] ?? '不在当前通讯录').toLowerCase().contains(query),
        )
        .toList();
    return SizedBox(
      height: 425,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '选中的联系人在私聊或群聊中发言时显示星标。特别关注也遵守免打扰和消息保护规则。',
            style: context.secondaryText,
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (text) =>
                      setState(() => query = text.trim().toLowerCase()),
                  decoration: const InputDecoration(
                    hintText: '搜索联系人',
                    prefixIcon: Icon(Icons.search_rounded),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilterChip(
                selected: selectedOnly,
                label: Text('已选 ${selected.length}'),
                onSelected: (value) => setState(() => selectedOnly = value),
              ),
              IconButton(
                onPressed: loading || busy ? null : _reload,
                tooltip: '刷新联系人',
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (loadFailed) const MessageLine('联系人加载失败，请点击刷新。已保存的关注仍可移除。'),
          const Divider(),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                ? Center(
                    child: Text(
                      query.isNotEmpty
                          ? '没有匹配的联系人'
                          : selectedOnly
                          ? '尚未添加特别关注'
                          : '暂无联系人',
                    ),
                  )
                : ListView.builder(
                    key: ValueKey((selectedOnly, query)),
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final id = visible[index];
                      final name = names[id];
                      final suffix = id.toString();
                      final disambiguate =
                          name == null ||
                          name.isEmpty ||
                          duplicates.contains(name);
                      return CheckboxListTile(
                        controlAffinity: ListTileControlAffinity.leading,
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          name == null
                              ? loadFailed
                                    ? '暂时无法核实'
                                    : '不在当前通讯录'
                              : name.isEmpty
                              ? '未命名联系人'
                              : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.type.bodyMedium,
                        ),
                        secondary: disambiguate
                            ? Text(
                                'ID 尾号 ${suffix.length > 4 ? suffix.substring(suffix.length - 4) : suffix}',
                                style: context.type.bodySmall,
                              )
                            : null,
                        value: selected.contains(id),
                        onChanged: busy ? null : (v) => _toggle(id, v ?? false),
                      );
                    },
                  ),
          ),
          const Divider(),
          const SizedBox(height: 8),
          Text('移出通讯录后仍会显示星标，请在这里取消勾选并保存。', style: context.type.bodySmall),
          MessageLine(error),
          const SizedBox(height: 10),
          SaveActions(
            before: TextButton(
              onPressed: busy || selected.isEmpty
                  ? null
                  : () => setState(() {
                      selected.clear();
                      error = '';
                    }),
              child: const Text('清空已选'),
            ),
            onSave: busy || loading
                ? null
                : () => perform(
                    () => context.actions.saveFavorites(
                      Set.unmodifiable(selected),
                    ),
                    close: true,
                  ),
          ),
        ],
      ),
    );
  }
}
