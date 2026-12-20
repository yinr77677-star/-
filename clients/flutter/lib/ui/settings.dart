import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'common.dart';
import '../application/contract.dart';
import 'secret_field.dart';

Future<void> showWebhook(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) =>
      const Sheet(title: '企业微信机器人', child: WebhookForm(editing: true)),
);

Future<void> showProxy(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => const Sheet(title: 'Telegram 代理', child: _ProxyForm()),
);

Future<void> showProtection(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => const Sheet(title: '连接保护', child: _ProtectionForm()),
);

class WebhookForm extends StatefulWidget {
  const WebhookForm({super.key, this.editing = false});
  final bool editing;

  @override
  State<WebhookForm> createState() => _WebhookFormState();
}

class _WebhookFormState extends State<WebhookForm> with ViewAction {
  static final _url = RegExp(
    r'^https://qyapi\.weixin\.qq\.com/cgi-bin/webhook/send\?key=[a-zA-Z0-9._~-]{1,512}$',
  );

  late final _address = TextEditingController(text: context.actions.webhook);
  bool tested = false;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _signOut() async {
    if (await confirmLogout(context) && mounted) {
      await perform(context.actions.logout);
    }
  }

  Future<void> _test() async {
    setState(() => tested = false);
    final ok = await perform(
      () => context.actions.testWebhook(_address.text.trim()),
    );
    if (ok && mounted) setState(() => tested = true);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.presenter;
    final address = _address.text.trim();
    final valid = _url.hasMatch(address);
    final save = valid && !busy
        ? () => perform(() => vm.saveWebhook(address), close: widget.editing)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.editing) ...[
          Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                color: context.colors.secondary,
                size: 18,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  vm.accountName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: busy ? null : () => showProxy(context),
                child: const Text('代理设置'),
              ),
              TextButton(
                onPressed: busy ? null : _signOut,
                child: const Text('切换账号'),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Text(
            '连接企业微信',
            style: context.type.headlineSmall!.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          '打开企业微信群设置，添加消息推送机器人，复制机器人的 Webhook 地址。',
          style: context.secondaryText,
        ),
        const SizedBox(height: 20),
        SecretField(
          controller: _address,
          label: '群机器人 Webhook',
          enabled: !busy,
          onChanged: (_) => setState(() {
            tested = false;
            error = '';
          }),
        ),
        if (address.isNotEmpty && !valid) const MessageLine('请填写完整的企业微信机器人地址。'),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: valid && !busy ? _test : null,
            icon: const Icon(Icons.send_outlined, size: 17),
            label: const Text('发送测试消息'),
          ),
        ),
        const SizedBox(height: 8),
        Text('测试会向目标群发送「✅ 消息桥连接成功」，所有群成员都能看到。', style: context.secondaryText),
        if (tested) const MessageLine('测试消息已送达', mood: MessageMood.success),
        MessageLine(error),
        const SizedBox(height: 20),
        if (widget.editing)
          SaveActions(label: '保存并应用', onSave: save)
        else ...[
          FilledButton(onPressed: save, child: const Text('下一步')),
          const SizedBox(height: 10),
          const MessageLine('地址由本机安全存储保护。', mood: MessageMood.info),
        ],
      ],
    );
  }
}

class _ProxyForm extends StatefulWidget {
  const _ProxyForm();

  @override
  State<_ProxyForm> createState() => _ProxyFormState();
}

class _ProxyFormState extends State<_ProxyForm> with ViewAction {
  late final initial = context.actions.proxy;
  late ProxyMode mode = initial.mode;
  late final _host = TextEditingController(
    text: initial.host.isEmpty ? '127.0.0.1' : initial.host,
  );
  late final _port = TextEditingController(
    text: initial.port > 0 ? initial.port.toString() : '7890',
  );
  bool tested = false;

  void _edited(String _) => setState(() {
    tested = false;
    error = '';
  });

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _probe(ProxyConfig config) async {
    setState(() => tested = false);
    final ok = await perform(() => context.actions.testProxy(config));
    if (ok && mounted) setState(() => tested = true);
  }

  @override
  Widget build(BuildContext context) {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text) ?? 0;
    final valid =
        !mode.manual ||
        (RegExp(r'^[A-Za-z0-9._:-]{1,253}$').hasMatch(host) &&
            port > 0 &&
            port < 65536);
    final config = (
      mode: mode,
      host: mode.manual ? host : initial.host,
      port: mode.manual ? port : initial.port,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 7,
          runSpacing: 5,
          children: [
            for (final option in ProxyMode.values)
              ChoiceChip(
                label: Text(option.label),
                selected: option == mode,
                showCheckmark: false,
                onSelected: busy
                    ? null
                    : (_) => setState(() {
                        mode = option;
                        error = '';
                        tested = false;
                      }),
              ),
          ],
        ),
        const SizedBox(height: 15),
        if (mode.manual) ...[
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _host,
                  enabled: !busy,
                  onChanged: _edited,
                  decoration: const InputDecoration(labelText: '主机'),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 105,
                child: TextField(
                  controller: _port,
                  enabled: !busy,
                  onChanged: _edited,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(5),
                  ],
                  decoration: const InputDecoration(labelText: '端口'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('请填写代理软件中的主机及端口。仅支持无需认证的代理。', style: context.secondaryText),
          if (!valid) const MessageLine('请检查代理主机与端口，端口范围为 1 到 65535。'),
        ] else
          Text(
            mode == ProxyMode.automatic
                ? '自动读取系统 SOCKS 或 HTTP 代理。使用 PAC 脚本时，请改为手动填写端口。'
                : '不为 Telegram 单独指定代理。系统 VPN 或 TUN 仍可能影响网络连接。',
            style: context.secondaryText,
          ),
        const SizedBox(height: 10),
        Text('此设置只用于 Telegram，企业微信提醒使用系统网络。', style: context.type.bodySmall),
        if (tested) const MessageLine('连接成功', mood: MessageMood.success),
        MessageLine(error),
        const SizedBox(height: 20),
        SaveActions(
          before: OutlinedButton(
            onPressed: busy || !valid ? null : () => _probe(config),
            child: const Text('测试连接'),
          ),
          onSave: busy || !valid
              ? null
              : () => perform(
                  () => context.actions.saveProxy(config),
                  close: true,
                ),
        ),
      ],
    );
  }
}

class _ProtectionForm extends StatefulWidget {
  const _ProtectionForm();

  @override
  State<_ProtectionForm> createState() => _ProtectionFormState();
}

class _ProtectionFormState extends State<_ProtectionForm> with ViewAction {
  late final initial = context.actions.protection;
  late bool auto = initial.switchNode;
  late bool desktop = initial.desktop;
  late bool group = initial.group;
  late int delay = initial.delay;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('持续断线多久后提醒', style: context.type.titleSmall),
        const SizedBox(height: 5),
        Wrap(
          spacing: 7,
          runSpacing: 5,
          children: [
            for (final seconds in const [15, 30, 60, 120])
              ChoiceChip(
                label: Text('$seconds 秒'),
                selected: delay == seconds,
                showCheckmark: false,
                onSelected: busy
                    ? null
                    : (_) => setState(() => delay = seconds),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '短暂断线会先在原线路重连。超过等待时间才发送提醒，恢复后再通知一次。',
          style: context.secondaryText,
        ),
        const SizedBox(height: 12),
        const Divider(),
        PreferenceRow(
          '断线自动切换节点',
          auto,
          busy ? null : (v) => setState(() => auto = v),
          description: '限兼容的 Clash / Mihomo 控制器。切换会改变浏览器等共用应用的出口 IP。恢复后保留新节点。',
        ),
        const Divider(),
        PreferenceRow(
          '系统通知',
          desktop,
          busy ? null : (v) => setState(() => desktop = v),
          description: '请在操作系统中允许消息桥显示通知。',
        ),
        const Divider(),
        PreferenceRow(
          '企业微信群异常提醒',
          group,
          busy ? null : (v) => setState(() => group = v),
          description: '群成员能看到中断、恢复及登录异常等运行状态，不显示节点和账号。',
        ),
        MessageLine(error),
        const SizedBox(height: 18),
        SaveActions(
          onSave: busy
              ? null
              : () => perform(
                  () => context.actions.saveProtection((
                    switchNode: auto,
                    desktop: desktop,
                    group: group,
                    delay: delay,
                  )),
                  close: true,
                ),
        ),
      ],
    );
  }
}
