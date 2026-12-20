/// Optional developer command. Pass OUTPUT_DIR, CJK_FONT and LATIN_FONT as
/// --dart-define values to flutter test test/ui/preview.dart. All data is fake.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:message_bridge/ui/bridge_app.dart';
import 'package:message_bridge/application/contract.dart';

import 'fixture.dart';

Future<void> registerFont(String family, String path) async {
  final font = FontLoader(family)
    ..addFont(
      File(path).readAsBytes().then((data) => ByteData.sublistView(data)),
    );
  await font.load();
}

void main() {
  const output = String.fromEnvironment('OUTPUT_DIR');
  const chinese = String.fromEnvironment('CJK_FONT');
  const latin = String.fromEnvironment('LATIN_FONT');
  const emoji = String.fromEnvironment('EMOJI_FONT');

  testWidgets('render offline UI previews', (tester) async {
    expect([output, chinese, latin].every((s) => s.isNotEmpty), isTrue);
    final dir = Directory(output);
    await tester.runAsync(() async {
      await dir.create(recursive: true);
      await registerFont('Roboto', latin);
      await registerFont('PingFang SC', chinese);
      if (emoji.isNotEmpty) await registerFont('Apple Color Emoji', emoji);
      await registerFont(
        'MaterialIcons',
        'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
      );
    });
    final target = GlobalKey();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(980, 700);
    final vm = Fixture(phase: BridgePhase.login);
    await tester.pumpWidget(
      RepaintBoundary(
        key: target,
        child: BridgeApp(presenter: vm),
      ),
    );
    Future<void> capture(String file) async {
      await tester.pumpAndSettle();
      final boundary =
          target.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${dir.path}/$file.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/icon.png'),
        tester.element(find.byType(Image).first),
      ),
    );
    await capture('登录');
    await vm.start();
    await capture('主面板');
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await capture('深色主面板');
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
