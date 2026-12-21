import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show MaterialApp, Scaffold, FilledButton;

import 'application/bridge_view_model.dart';
import 'data/engine.dart';
import 'data/repository.dart';
import 'data/runtime.dart';
import 'desktop/desktop.dart';
import 'guard/connection_guard.dart';
import 'ui/bridge_app.dart';
import 'application/contract.dart';

Future<void> main(List<String> arguments) async {
  // Offline packaging probe. Check the same compiled value used to log in
  // without reading the user's profile or starting a worker.
  if (arguments.length == 1 && arguments.first == '--check-credentials') {
    exit(AppKeys.compiled == null ? 3 : 0);
  }
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = AppRuntime();
  // Installer smoke test only. No tray, credentials, network or instance lock.
  if (arguments.length == 1 && arguments.first == '--check-engine') {
    try {
      final command = await runtime.command();
      final result = await Process.run(command.first, [
        ...command.skip(1),
        '--check-reminder-privacy',
      ]);
      final data = jsonDecode(result.stdout as String);
      exit(
        result.exitCode == 0 &&
                data is Packet &&
                data['ok'] == true &&
                data['event'] == 'reminder_privacy' &&
                data['policy'] == 3
            ? 0
            : 1,
      );
    } catch (_) {
      exit(1);
    }
  }
  final desktop = DesktopServices();
  late final BridgeViewModel model;
  bool closing = false;
  Future<void> quit() async {
    if (closing) return;
    closing = true;
    try {
      await model.shutdown().timeout(const Duration(seconds: 8));
    } finally {
      try {
        await desktop.dispose().timeout(const Duration(seconds: 3));
      } finally {
        exit(0);
      }
    }
  }

  model = BridgeViewModel(
    repository: BridgeRepository(SecureStore(), PreferenceStore()),
    engine: PipeEngine(runtime.command),
    keys: AppKeys.compiled,
    desktop: desktop,
    controller: MihomoController(runtime.command),
    onQuit: quit,
  );
  try {
    final first = await desktop.initialize(
      onToggle: () async {
        try {
          if (model.phase != BridgePhase.panel) {
            await desktop.show();
            return;
          }
          if (model.running) {
            await model.stop();
          } else {
            await model.start();
          }
        } catch (_) {
          await desktop.show();
        }
      },
      onQuit: quit,
    );
    if (!first) exit(0);
  } catch (_) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('桌面服务启动失败，请检查系统权限后重新打开消息桥。'),
                const SizedBox(height: 16),
                FilledButton(onPressed: () => exit(1), child: const Text('退出')),
              ],
            ),
          ),
        ),
      ),
    );
    return;
  }
  runApp(BridgeApp(presenter: model));
  unawaited(model.initialize());
}
