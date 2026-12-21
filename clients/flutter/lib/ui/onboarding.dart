import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'bridge_scene.dart';
import 'common.dart';
import '../application/contract.dart';
import 'secret_field.dart';
import 'settings.dart';

class Onboarding extends StatelessWidget {
  const Onboarding({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.presenter;
    final step = switch (vm.phase) {
      BridgePhase.target => 1,
      BridgePhase.scope => 2,
      _ => 0,
    };
    final page = switch (vm.phase) {
      BridgePhase.setup => const _Setup(),
      BridgePhase.login => vm.needsPassword ? const _Password() : const _Scan(),
      BridgePhase.target => const WebhookForm(),
      BridgePhase.scope => const _Consent(),
      _ => const Center(child: CircularProgressIndicator()),
    };
    return Material(
      color: context.colors.surface,
      child: LayoutBuilder(
        builder: (context, area) {
          final wide = area.maxWidth >= 730 && area.maxHeight >= 480;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                SizedBox(
                  width: (area.maxWidth * .33).clamp(238, 350),
                  child: _Rail(step),
                ),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(26),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 450),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!wide) ...[
                            Row(
                              children: [
                                const Brand(small: true),
                                const Spacer(),
                                Text(
                                  '${step + 1} / 3',
                                  style: context.secondaryText,
                                ),
                                const AppMenu(),
                              ],
                            ),
                            const SizedBox(height: 22),
                          ],
                          page,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail(this.step);

  final int step;

  @override
  Widget build(BuildContext context) {
    final dark = context.colors.brightness == Brightness.dark;
    final colors = dark
        ? const [Color(0xff1b263b), Color(0xff163752), Color(0xff126582)]
        : const [Color(0xfff2f7ff), Color(0xffdaefff), Color(0xff83dff7)];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 190,
            child: BridgeScene(),
          ),
          SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Brand(),
                      ),
                    ),
                    AppMenu(),
                  ],
                ),
                const SizedBox(height: 46),
                for (var i = 0; i < 3; i++) ...[
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 15,
                        backgroundColor: i < step
                            ? context.colors.secondary
                            : i == step
                            ? context.colors.primary
                            : context.colors.surface.withValues(alpha: .65),
                        child: i < step
                            ? Icon(
                                Icons.done_rounded,
                                color: context.colors.onSecondary,
                                size: 18,
                              )
                            : Text(
                                '${i + 1}',
                                style: TextStyle(
                                  color: step == i
                                      ? context.colors.onPrimary
                                      : context.colors.onSurfaceVariant,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          const ['登录 Telegram', '连接企业微信', '确认提醒范围'][i],
                          style: TextStyle(
                            color: i == step
                                ? context.colors.onSurface
                                : context.colors.onSurfaceVariant,
                            fontSize: 14,
                            fontWeight: i == step
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (i < 2)
                    Container(
                      width: 1.5,
                      height: 22,
                      margin: const EdgeInsets.fromLTRB(14, 6, 0, 6),
                      color: context.colors.onSurface.withValues(alpha: .16),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Setup extends StatefulWidget {
  const _Setup();

  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> with ViewAction {
  @override
  Widget build(BuildContext context) {
    final vm = context.presenter;
    return Column(
      children: [
        Icon(
          Icons.lock_outline_rounded,
          color: context.colors.primary,
          size: 54,
        ),
        const SizedBox(height: 18),
        _Title(vm.issue.isEmpty ? '开发预览版' : '请检查本机设置'),
        const SizedBox(height: 12),
        if (vm.issue.isEmpty)
          Text(
            '此版本未内置有效的应用凭据，无法扫码登录。请向发布者获取试用版，无需自行配置。',
            style: context.secondaryText,
            textAlign: TextAlign.center,
          )
        else ...[
          MessageLine(error.isNotEmpty ? error : vm.issue),
          const SizedBox(height: 18),
          FilledButton.icon(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: busy ? null : () => perform(vm.initialize),
            label: Text(busy ? '重试中…' : '重试'),
          ),
        ],
        const SizedBox(height: 24),
        Text('消息桥 1.0.6 · Flutter 预览版', style: context.type.bodySmall),
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: context.type.headlineSmall!.copyWith(fontWeight: FontWeight.w700),
    );
  }
}

class _Scan extends StatefulWidget {
  const _Scan();

  @override
  State<_Scan> createState() => _ScanState();
}

class _ScanState extends State<_Scan> with ViewAction {
  @override
  Widget build(BuildContext context) {
    final vm = context.presenter;
    final qr = vm.qrUrl;
    return Column(
      children: [
        const _Title('扫码登录 Telegram'),
        const SizedBox(height: 9),
        Text(
          '在手机 Telegram 打开「设置 → 设备 → 连接桌面设备」',
          style: context.secondaryText,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Container(
          width: 218,
          height: 218,
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: Colors.white,
            border: Border.all(color: context.colors.outlineVariant),
            boxShadow: const [
              BoxShadow(
                color: Color(0x12082045),
                offset: Offset(0, 7),
                blurRadius: 24,
              ),
            ],
          ),
          child: qr != null && qr.startsWith('tg://login?token=')
              ? QrImageView(
                  data: qr,
                  semanticsLabel: 'Telegram 登录二维码',
                  size: 198,
                )
              : Center(
                  child: vm.issue.isEmpty || busy
                      ? const CircularProgressIndicator(
                          color: Color(0xff1764d7),
                        )
                      : const Icon(
                          Icons.qr_code_rounded,
                          size: 48,
                          color: Colors.blueGrey,
                        ),
                ),
        ),
        const SizedBox(height: 10),
        if (vm.issue.isNotEmpty || error.isNotEmpty)
          MessageLine(vm.issue.isNotEmpty ? vm.issue : error)
        else if (qr == null && !busy)
          MessageLine(vm.note, mood: MessageMood.info),
        TextButton.icon(
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(busy ? '正在获取二维码…' : '刷新二维码'),
          onPressed: busy ? null : () => perform(vm.refreshLogin),
        ),
        const SizedBox(height: 12),
        Material(
          borderRadius: BorderRadius.circular(12),
          color: context.colors.surfaceContainerLow,
          child: ListTile(
            leading: Icon(Icons.public_rounded, color: context.colors.primary),
            title: const Text('代理设置', style: TextStyle(fontSize: 14)),
            trailing: SizedBox(
              width: 150,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      formatProxy(vm.proxy),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: context.type.bodySmall,
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onTap: () => showProxy(context),
          ),
        ),
        const SizedBox(height: 16),
        Text('二维码过期后自动刷新，登录会话只保存在本机。', style: context.type.bodySmall),
      ],
    );
  }
}

class _Password extends StatefulWidget {
  const _Password();

  @override
  State<_Password> createState() => _PasswordState();
}

class _PasswordState extends State<_Password> with ViewAction {
  final _password = TextEditingController();

  void _submit() {
    if (_password.text.isEmpty || busy || context.actions.passwordPending) {
      return;
    }
    FocusScope.of(context).unfocus();
    perform(() => context.actions.submitPassword(_password.text));
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.presenter;
    final pending = busy || vm.passwordPending;
    return Column(
      children: [
        Icon(Icons.shield_outlined, size: 52, color: context.colors.primary),
        const SizedBox(height: 16),
        const _Title('两步验证'),
        const SizedBox(height: 10),
        Text(
          '输入 Telegram 云密码。消息桥不会保存此密码。',
          textAlign: TextAlign.center,
          style: context.secondaryText,
        ),
        const SizedBox(height: 22),
        SecretField(
          label: '两步验证密码',
          controller: _password,
          enabled: !pending,
          autofocus: true,
          onChanged: (_) => setState(() => error = ''),
          onSubmit: _submit,
        ),
        MessageLine(error.isNotEmpty ? error : vm.issue),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: pending || _password.text.isEmpty ? null : _submit,
          child: Text(pending ? '验证中…' : '确认登录'),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: busy
              ? null
              : () {
                  _password.clear();
                  perform(vm.refreshLogin);
                },
          child: const Text('返回扫码登录'),
        ),
      ],
    );
  }
}

class _Consent extends StatefulWidget {
  const _Consent();

  @override
  State<_Consent> createState() => _ConsentState();
}

class _ConsentState extends State<_Consent> with ViewAction {
  bool agreed = false;

  @override
  Widget build(BuildContext context) {
    final vm = context.presenter;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: _Title('确认提醒范围')),
            TextButton(
              onPressed: busy ? null : () => showProxy(context),
              child: const Text('代理设置'),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (await confirmLogout(context) && context.mounted) {
                        await perform(vm.logout);
                      }
                    },
              child: const Text('切换账号'),
            ),
          ],
        ),
        const SizedBox(height: 13),
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: context.colors.secondary.withValues(alpha: .09),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '企业微信群会收到',
                  style: context.type.titleSmall!.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Wrap(
                  spacing: 18,
                  runSpacing: 6,
                  children: [Text('🔔 你有一条新消息'), Text('⭐ 你有一条新消息')],
                ),
                const SizedBox(height: 10),
                Text(
                  '提醒范围包括私聊、群聊、频道和自己发出的消息。特别关注的人发来私聊或在群里发言时显示星标，其他提醒显示铃铛。',
                  style: context.secondaryText,
                ),
                const SizedBox(height: 6),
                Text(
                  '群成员能看到时间、频率、星标和你主动开启的连接通知。提醒不含姓名、正文、附件、会话名称或账号 ID。',
                  style: context.secondaryText,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        PreferenceRow(
          '跳过免打扰对话',
          vm.filterMuted,
          busy ? null : (v) => perform(() => vm.setFilterMuted(v)),
        ),
        PreferenceRow(
          '提醒期间申请防休眠，允许熄屏',
          vm.keepAwake,
          busy ? null : (v) => perform(() => vm.setKeepAwake(v)),
        ),
        PreferenceRow(
          '登录系统后自动启动',
          vm.launchOnLogin,
          busy ? null : (v) => perform(() => vm.setLaunchOnLogin(v)),
        ),
        const Divider(),
        CheckboxListTile(
          title: const Text(
            '已核对目标群，同意按以上范围发送提醒',
            style: TextStyle(fontSize: 14),
          ),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: agreed,
          onChanged: busy ? null : (v) => setState(() => agreed = v ?? false),
        ),
        MessageLine(error.isNotEmpty ? error : vm.issue),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TextButton(
              onPressed: busy
                  ? null
                  : () {
                      setState(() => agreed = false);
                      showWebhook(context);
                    },
              child: const Text('修改目标群'),
            ),
            FilledButton(
              onPressed: busy || !agreed ? null : () => perform(vm.start),
              child: const Text('开始提醒'),
            ),
          ],
        ),
      ],
    );
  }
}
