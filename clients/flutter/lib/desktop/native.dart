import 'dart:io';

import 'package:flutter/services.dart';
import 'package:win32_registry/win32_registry.dart';

import 'storage.dart';

const macDesktop = MethodChannel('$desktopId/services');

/// Each system only changes the launch item registered to this application.
final class LoginItem {
  const LoginItem();

  static const _run = r'Software\Microsoft\Windows\CurrentVersion\Run';

  String get _windowsCommand => '"${Platform.resolvedExecutable}"';

  File _desktopFile() {
    final config = Platform.environment['XDG_CONFIG_HOME'];
    final home = Platform.environment['HOME'];
    final base = config != null && config.startsWith('/')
        ? config
        : home != null && home.startsWith('/')
        ? '$home/.config'
        : throw StateError('无法定位用户配置目录。');
    return File('$base/autostart/$desktopId.desktop');
  }

  Future<bool> isEnabled() async {
    if (Platform.isMacOS) {
      return await macDesktop.invokeMethod<bool>('getAutoStart') ?? false;
    }
    if (Platform.isWindows) {
      if (CURRENT_USER.getString(desktopId, path: _run) != _windowsCommand) {
        return false;
      }
      final approved = CURRENT_USER.getBinary(
        desktopId,
        path:
            r'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run',
      );
      // Leave a Task Manager override in place. The user can re-enable it there.
      return approved == null || approved.isEmpty || approved.first.isEven;
    }
    final file = _desktopFile();
    return await file.exists() &&
        await file.readAsString() ==
            loginDesktopEntry(Platform.resolvedExecutable);
  }

  Future<void> setEnabled(bool enabled) async {
    if (Platform.isMacOS) {
      await macDesktop.invokeMethod<void>('setAutoStart', enabled);
    } else if (Platform.isWindows) {
      final key = CURRENT_USER.create(_run);
      try {
        if (enabled) {
          key.setValue(desktopId, RegistryValue.string(_windowsCommand));
        } else if (key.getString(desktopId) != null) {
          key.removeValue(desktopId);
        }
      } finally {
        key.close();
      }
    } else {
      final file = _desktopFile();
      if (enabled) {
        await file.parent.create(recursive: true);
        // Write a new file and rename it, never follow an existing file link.
        final staging = File('${file.path}.$pid');
        await staging.create(exclusive: true);
        try {
          await staging.writeAsString(
            loginDesktopEntry(Platform.resolvedExecutable),
          );
          await staging.rename(file.path);
        } finally {
          if (await staging.exists()) await staging.delete();
        }
      } else if (await file.exists()) {
        await file.delete();
      }
    }
    if (await isEnabled() != enabled) {
      throw StateError('请在系统设置中确认登录启动权限。');
    }
  }
}

String loginDesktopEntry(String executable) {
  if (!executable.startsWith('/') ||
      executable.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    throw const FormatException('无效的程序路径。');
  }
  // The desktop-entry parser unescapes strings before parsing the Exec field.
  final path = executable
      .replaceAllMapped(RegExp(r'["`$\\]'), (m) => '\\${m[0]}')
      .replaceAll(r'\', r'\\')
      .replaceAll('%', '%%');
  return '''
[Desktop Entry]
Type=Application
Name=消息桥
Exec="$path"
Terminal=false
StartupNotify=false
''';
}
