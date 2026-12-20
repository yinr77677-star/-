import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'engine.dart';

final class AppKeys {
  const AppKeys(this.id, this.hash);
  final int id;
  final String hash;
  Packet get fields => {'api_id': id, 'api_hash': hash};

  static AppKeys? parse(Object? value) {
    if (value is! Packet || value.length != 2) return null;
    final id = value['api_id'];
    final hash = value['api_hash'];
    if (id is! int ||
        id < 1 ||
        id >= 1 << 31 ||
        hash is! String ||
        !RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(hash)) {
      return null;
    }
    return AppKeys(id, hash);
  }
}

class AppRuntime {
  String get _root {
    final exe = p.dirname(Platform.resolvedExecutable);
    return Platform.isMacOS
        ? p.join(p.dirname(exe), 'Resources', 'MessageBridge')
        : p.join(exe, 'MessageBridge');
  }

  Future<List<String>> command() async {
    if (kDebugMode) {
      final env = Platform.environment;
      final python = env['MB_PYTHON'];
      final script = env['MB_SCRIPT'];
      if (python != null &&
          script != null &&
          p.isAbsolute(python) &&
          p.isAbsolute(script)) {
        return [python, '-I', '-B', script];
      }
    }
    final cpu = Abi.current() == Abi.macosArm64 ? 'arm64' : 'x86_64';
    return [
      p.join(
        _root,
        'engine',
        ifMac(cpu),
        Platform.isWindows ? 'bridge.exe' : 'bridge',
      ),
    ];
  }

  String ifMac(String cpu) => Platform.isMacOS ? cpu : '';

  Future<AppKeys?> keys() async {
    final packaged = File(p.join(_root, 'Application.json'));
    final config = await packaged.exists()
        ? packaged
        : File(
            p.join(
              (await getApplicationSupportDirectory()).path,
              'Application.json',
            ),
          );
    if (!await config.exists() || await config.length() > 1024) return null;
    return AppKeys.parse(jsonDecode(await config.readAsString()));
  }
}
