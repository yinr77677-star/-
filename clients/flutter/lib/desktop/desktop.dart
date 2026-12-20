import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/widgets.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'native.dart';
import 'power.dart';
import 'single_instance.dart';
import 'storage.dart';

export 'proxy.dart' show detectSystemProxy;
export 'storage.dart' show KeyValueStore, SecureStore, PreferenceStore;

typedef DesktopCallback = Future<void> Function();

/// Desktop lifecycle, with optional integrations isolated from the main UI.
/// Initialization must follow WidgetsFlutterBinding.ensureInitialized().
class DesktopServices with WindowListener, TrayListener {
  final _power = PowerGuard();
  final _login = const LoginItem();
  final _ready = Completer<void>();
  late final InstanceLock _instance;
  late final DesktopCallback _toggle;
  late final DesktopCallback _quit;
  bool _quitting = false;
  bool _disposed = false;
  bool _tray = false;
  bool _notifierReady = false;
  LocalNotification? _notification;
  (String, bool, bool, String)? _lastMenu;

  Future<bool> initialize({
    required DesktopCallback onToggle,
    required DesktopCallback onQuit,
  }) async {
    _toggle = onToggle;
    _quit = onQuit;
    final support = await getApplicationSupportDirectory();
    _instance = InstanceLock(Directory('${support.path}/$desktopId'));
    if (!await _instance.acquire(() async {
      await _ready.future;
      if (!_disposed) await show();
    })) {
      return false;
    }
    try {
      await windowManager.ensureInitialized();
      windowManager.addListener(this);
      await windowManager.setPreventClose(true);
      await windowManager.waitUntilReadyToShow(
        const WindowOptions(
          size: Size(980, 700),
          minimumSize: Size(760, 540),
          title: '消息桥',
          center: true,
        ),
      );
      try {
        trayManager.addListener(this);
        await trayManager.setIcon(
          Platform.isWindows ? 'assets/tray.ico' : 'assets/tray.png',
        );
        _tray = true;
        await updateTray(status: '正在启动', running: false, canToggle: false);
      } catch (_) {
        // A missing panel must never strand an invisible process.
        _tray = false;
        trayManager.removeListener(this);
      }
      await show();
      return true;
    } catch (_) {
      await dispose();
      rethrow;
    } finally {
      _ready.complete();
    }
  }

  Future<void> show() async {
    if (_disposed) return;
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onWindowClose() {
    if (!_quitting && !_disposed) unawaited(_close());
  }

  Future<void> _close() async {
    if (_tray && await _panelAvailable()) {
      await windowManager.hide();
    } else {
      // Without a tray (e.g. plain GNOME), allow restoration from the taskbar.
      await windowManager.minimize();
    }
  }

  Future<bool> _panelAvailable() async {
    if (!Platform.isLinux) return true;
    const watcher = 'org.kde.StatusNotifierWatcher';
    final client = DBusClient.session();
    const limit = Duration(seconds: 2);
    try {
      if (!await client.nameHasOwner(watcher).timeout(limit)) return false;
      final panel = DBusRemoteObject(
        client,
        name: watcher,
        path: DBusObjectPath('/StatusNotifierWatcher'),
      );
      final value = await panel
          .getProperty(watcher, 'IsStatusNotifierHostRegistered')
          .timeout(limit);
      return value.asBoolean();
    } catch (_) {
      return false;
    } finally {
      await client.close();
    }
  }

  Future<void> updateTray({
    required String status,
    required bool running,
    bool canToggle = true,
    String? indicator,
  }) async {
    if (!_tray || _disposed) return;
    final dot = indicator ?? trayIndicator(status, running: running);
    final state = (status, running, canToggle, dot);
    if (_lastMenu == state) return;
    final menu = Menu(
      items: [
        MenuItem(label: '$dot $status', disabled: true),
        MenuItem.separator(),
        MenuItem(key: 'show', label: '打开消息桥'),
        MenuItem(
          key: 'toggle',
          label: running ? '停止提醒' : '开始提醒',
          disabled: !canToggle,
        ),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: '退出消息桥'),
      ],
    );
    await trayManager.setContextMenu(menu);
    if (!Platform.isLinux) await trayManager.setToolTip('消息桥 · $status');
    if (Platform.isMacOS) await trayManager.setTitle(dot);
    _lastMenu = state;
  }

  @override
  void onTrayIconMouseDown() {
    if (Platform.isMacOS) {
      unawaited(trayManager.popUpContextMenu());
    } else {
      unawaited(show());
    }
  }

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    if (menuItem.disabled || _quitting || _disposed) return;
    switch (menuItem.key) {
      case 'show':
        unawaited(show());
      case 'toggle':
        unawaited(_toggle());
      case 'quit':
        _quitting = true;
        unawaited(_quit());
    }
  }

  Future<void> requestNotificationPermission() async {
    if (_disposed || !Platform.isMacOS) return;
    final allowed = await macDesktop.invokeMethod<bool>(
      'requestNotificationPermission',
    );
    if (allowed != true) throw StateError('请在系统设置中允许消息桥发送通知。');
  }

  Future<void> notify(String title, String body) async {
    if (_disposed) return;
    if (Platform.isMacOS) {
      await requestNotificationPermission();
      await macDesktop.invokeMethod<void>('notify', {
        'title': title,
        'body': body,
      });
      return;
    }
    if (Platform.isLinux) {
      final client = DBusClient.session();
      const service = 'org.freedesktop.Notifications';
      try {
        // libnotify IDs can be reused while an older notice is still shown.
        // Let the session service own each notice and the expiration policy.
        await client
            .callMethod(
              destination: service,
              path: DBusObjectPath('/org/freedesktop/Notifications'),
              interface: service,
              name: 'Notify',
              values: [
                const DBusString('消息桥'),
                const DBusUint32(0),
                const DBusString(desktopId),
                DBusString(title),
                DBusString(const HtmlEscape().convert(body)),
                DBusArray.string([]),
                DBusDict.stringVariant({
                  'desktop-entry': const DBusString(desktopId),
                }),
                const DBusInt32(-1),
              ],
              replySignature: DBusSignature('u'),
            )
            .timeout(const Duration(seconds: 5));
      } finally {
        await client.close();
      }
      return;
    }
    if (!_notifierReady) {
      await localNotifier.setup(appName: '消息桥');
      _notifierReady = true;
    }
    // One status notification instance bounds in-memory listener ownership.
    final notice = _notification ??= LocalNotification(
      identifier: 'connection',
      title: title,
    )..onClick = () => unawaited(show());
    notice.title = title;
    notice.body = body;
    await notice.show();
  }

  Future<void> setAwake(bool enabled) =>
      _power.setEnabled(enabled && !_disposed);

  Future<bool> getAutoStart() => _login.isEnabled();

  Future<void> setAutoStart(bool enabled) => _login.setEnabled(enabled);

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    try {
      await Future.wait([
        _power.setEnabled(false),
        if (_tray) trayManager.destroy(),
        if (_notification != null) _notification!.destroy(),
      ]);
    } finally {
      await _instance.dispose();
    }
  }
}

String trayIndicator(String status, {required bool running}) {
  if (RegExp('失败|错误|异常|失效|不可用|断开').hasMatch(status)) return '🔴';
  if (RegExp('重连|重试|正在连接|连接中|启动|切换|测速|等待').hasMatch(status)) return '🟠';
  return running ? '🟢' : '⚪';
}
