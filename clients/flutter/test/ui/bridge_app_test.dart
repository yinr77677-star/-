import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:message_bridge/ui/bridge_app.dart';
import 'package:message_bridge/application/contract.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'fixture.dart';

Future<void> mount(
  WidgetTester tester,
  Fixture vm, {
  Size size = const Size(980, 700),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(BridgeApp(presenter: vm));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'developer preview never asks users to provide application keys',
    (tester) async {
      await mount(tester, Fixture(phase: BridgePhase.setup));
      expect(find.text('开发预览版'), findsOneWidget);
      expect(find.textContaining('无需自行配置'), findsOneWidget);
      expect(find.text('重新检查'), findsNothing);
      expect(find.text('重试'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(QrImageView), findsNothing);
    },
  );

  testWidgets('retry after a storage failure and keep QR tokens off screen', (
    tester,
  ) async {
    await mount(tester, Fixture(phase: BridgePhase.setup)..issue = '请解锁系统安全存储');
    await tap(tester, find.text('重试'));
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.textContaining('token='), findsNothing);
  });

  testWidgets('password visibility, exact input, submit remasking and retry', (
    tester,
  ) async {
    final vm = Fixture(phase: BridgePhase.login)..needsPassword = true;
    await mount(tester, vm);
    final field = find.byType(TextField);
    bool hidden() => tester.widget<TextField>(field).obscureText;
    expect(hidden(), isTrue);
    await tester.enterText(field, '  演示 Text   ');
    await tap(tester, find.byTooltip('显示两步验证密码'));
    expect(hidden(), isFalse);
    await tap(tester, find.text('确认登录'));
    expect(vm.submitted, '  演示 Text   ');
    expect(hidden(), isTrue);
    expect(find.text('密码错误'), findsOneWidget);
    await tap(tester, find.text('返回扫码登录'));
    expect(find.byType(QrImageView), findsOneWidget);
  });

  testWidgets(
    'storage errors are distinct from missing developer configuration',
    (tester) async {
      final vm = Fixture(phase: BridgePhase.setup)..issue = '请解锁系统安全存储';
      await mount(tester, vm);
      expect(find.text('请解锁系统安全存储'), findsOneWidget);
      expect(find.textContaining('开发预览版'), findsNothing);
      vm.qrUrl = null;
      vm.issue = '';
      vm.note = '正在请求二维码';
      vm.show(BridgePhase.login);
      await tester.pump();
      expect(find.text(vm.note), findsOneWidget);
      vm.issue = '网络暂不可用';
      vm.show(BridgePhase.login);
      await tester.pumpAndSettle();
      expect(find.text(vm.issue), findsOneWidget);
      expect(find.text(vm.note), findsNothing);
    },
  );

  testWidgets(
    'losing window focus remasks password and pending validation prevents reentry',
    (tester) async {
      final vm = Fixture(phase: BridgePhase.login)..needsPassword = true;
      await mount(tester, vm);
      final field = find.byType(TextField);
      await tester.enterText(field, 'sample');
      await tap(tester, find.byTooltip('显示两步验证密码'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      vm.passwordPending = true;
      vm.show(BridgePhase.login);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).enabled, isFalse);
      await tap(tester, find.text('验证中…'));
      expect(vm.submitted, isNull);
    },
  );

  testWidgets('user can switch accounts without consenting to reminders', (
    tester,
  ) async {
    final vm = Fixture(phase: BridgePhase.scope);
    await mount(tester, vm);
    await tap(tester, find.text('切换账号'));
    await tap(tester, find.text('退出登录'));
    expect(vm.phase, BridgePhase.login);
    expect(vm.running, isFalse);
  });

  testWidgets('webhook validation, explicit test and mandatory consent', (
    tester,
  ) async {
    final vm = Fixture(phase: BridgePhase.target)..webhook = '';
    await mount(tester, vm);
    final field = find.byType(TextField);
    final submit = find.text('下一步');
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    await tester.enterText(field, 'https://example.invalid/');
    await tester.pumpAndSettle();
    await tap(tester, submit);
    expect(vm.phase, BridgePhase.target);
    await tester.enterText(field, Fixture().webhook);
    await tester.pumpAndSettle();
    expect(vm.tests, 0);
    await tap(tester, find.text('发送测试消息'));
    expect(vm.tests, 1);
    await tap(tester, submit);
    expect(find.text('🔔 你有一条新消息'), findsOneWidget);
    expect(find.text('⭐ 你有一条新消息'), findsOneWidget);
    await tap(tester, find.text('开始提醒'));
    expect(vm.running, isFalse);
    await tap(tester, find.textContaining('已核对目标群'));
    await tap(tester, find.text('开始提醒'));
    expect(vm.status, BridgeStatus.online);
    await tap(tester, find.text('停止提醒'));
    expect(vm.running, isFalse);
  });

  testWidgets('proxy changes keep webhook draft and require consent to start', (
    tester,
  ) async {
    final vm = Fixture(phase: BridgePhase.target)..webhook = '';
    await mount(tester, vm, size: const Size(760, 540));
    final draft = Fixture().webhook;
    await tester.enterText(find.byType(TextField), draft);
    await tester.pumpAndSettle();
    await tap(tester, find.text('代理设置'));
    await tap(tester, find.text('HTTP'));
    await tap(tester, find.text('保存'));
    expect(vm.proxy.mode, ProxyMode.http);
    expect(vm.phase, BridgePhase.target);
    expect(vm.webhook, isEmpty);
    await tap(tester, find.text('下一步'));
    expect(vm.webhook, draft);
    await tap(tester, find.text('代理设置'));
    await tap(tester, find.text('SOCKS5'));
    await tap(tester, find.text('保存'));
    expect(vm.proxy.mode, ProxyMode.socks5);
    expect(vm.phase, BridgePhase.scope);
    await tap(tester, find.text('开始提醒'));
    expect(vm.running, isFalse);
    expect(vm.tests, 0);
  });

  testWidgets('awake preference never guarantees uninterrupted delivery', (
    tester,
  ) async {
    final vm = Fixture()
      ..status = BridgeStatus.online
      ..issue = '防休眠未生效，请检查系统电源策略';
    await mount(tester, vm);
    expect(find.text(vm.issue), findsOneWidget);
    final warning = find.textContaining('系统休眠或断网会中断提醒');
    expect(warning, findsOneWidget);
    await tap(tester, find.text('提醒期间申请防休眠'));
    expect(vm.keepAwake, isFalse);
    expect(warning, findsOneWidget);
    await tap(tester, find.text('停止提醒'));
    expect(warning, findsNothing);
  });

  testWidgets('proxy port validation and opt-in connection protection', (
    tester,
  ) async {
    final vm = Fixture();
    await mount(tester, vm);
    await tap(tester, find.text('代理设置'));
    await tap(tester, find.text('SOCKS5'));
    await tester.enterText(find.byType(TextField).last, '65536');
    await tester.pumpAndSettle();
    await tap(tester, find.text('保存'));
    expect(vm.proxy.mode, ProxyMode.automatic);
    await tester.enterText(find.byType(TextField).last, '7891');
    await tester.pumpAndSettle();
    await tap(tester, find.text('保存'));
    expect(vm.proxy.mode, ProxyMode.socks5);
    expect(vm.proxy.port, 7891);
    await tap(tester, find.text('连接保护'));
    await tap(tester, find.text('60 秒'));
    await tap(tester, find.text('断线自动切换节点'));
    expect(vm.protection.switchNode, isFalse);
    await tap(tester, find.text('保存'));
    expect(vm.protection, (
      switchNode: true,
      desktop: true,
      group: false,
      delay: 60,
    ));
  });

  testWidgets(
    'contact search, removed contacts, refresh, save and account change',
    (tester) async {
      final vm = Fixture()..favorites = {83};
      await mount(tester, vm);
      expect(vm.contactsRequests, 0);
      await tap(tester, find.text('特别关注'));
      expect(find.text('不在当前通讯录'), findsOneWidget);
      await tap(tester, find.text('不在当前通讯录'));
      await tester.enterText(find.byType(TextField), '乙');
      await tester.pumpAndSettle();
      expect(find.text('演示用户甲'), findsNothing);
      await tap(tester, find.text('演示用户乙'));
      expect(vm.favorites, {83});
      await tap(tester, find.byTooltip('刷新联系人'));
      expect(vm.contactsRequests, 2);
      await tap(tester, find.text('保存'));
      expect(vm.favorites, {82});
      await tap(tester, find.text('特别关注'));
      vm.show(BridgePhase.login);
      await tester.pumpAndSettle();
      expect(find.text('演示用户甲'), findsNothing);
      expect(find.byType(QrImageView), findsOneWidget);
    },
  );

  testWidgets('failure shortcut, journal filters and confirmed clearing', (
    tester,
  ) async {
    final vm = Fixture();
    await mount(tester, vm);
    await tap(tester, find.text('今日失败'));
    expect(find.text('投递失败'), findsOneWidget);
    expect(find.text('投递完成'), findsNothing);
    await tap(tester, find.text('全部 2'));
    expect(find.text('投递完成'), findsOneWidget);
    await tap(tester, find.text('清空日志'));
    expect(vm.logs, isNotEmpty);
    await tap(tester, find.text('清空全部'));
    expect(vm.logs, isEmpty);
    expect(vm.failed, 1);
  });

  testWidgets('quit accessible during login without tray', (tester) async {
    final vm = Fixture(phase: BridgePhase.login);
    await mount(tester, vm);
    await tap(tester, find.byTooltip('应用菜单'));
    await tap(tester, find.text('退出应用'));
    expect(vm.quitRequested, isFalse);
    await tap(tester, find.text('退出应用'));
    expect(vm.quitRequested, isTrue);
  });

  for (final size in const [Size(760, 540), Size(500, 600)]) {
    testWidgets('dark desktop layout $size', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final vm = Fixture()..status = BridgeStatus.online;
      await mount(tester, vm, size: size);
      for (final menu in ['连接保护', '特别关注', '运行日志', '代理设置', '企业微信']) {
        await tap(tester, find.text(menu).first);
        await tap(tester, find.byTooltip('关闭'));
      }
      for (final phase in [
        BridgePhase.setup,
        BridgePhase.login,
        BridgePhase.target,
        BridgePhase.scope,
      ]) {
        vm.show(phase);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }
}
