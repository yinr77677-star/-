import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'engine.dart';

final class AppKeys {
  const AppKeys(this.id, this.hash);
  final int id;
  final String hash;
  Packet get fields => {'api_id': id, 'api_hash': hash};

  /// Injected by Flutter at compile time. Never consult local files,
  /// environment variables from the running app or a user's profile.
  static final AppKeys? compiled = parse(const {
    'api_id': int.fromEnvironment('api_id'),
    'api_hash': String.fromEnvironment('api_hash'),
  });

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
    final engine = p.join(_root, 'engine');
    if (Platform.isMacOS) {
      final cpu = Abi.current() == Abi.macosArm64 ? 'arm64' : 'x86_64';
      return [p.join(engine, cpu, 'bridge')];
    }
    return [p.join(engine, Platform.isWindows ? 'bridge.exe' : 'bridge')];
  }
}
