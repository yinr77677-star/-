import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Only these fields cross the pipe. Never attach a snapshot to a log or alert.
final class NodeSnapshot {
  const NodeSnapshot({
    required this.revision,
    required this.selected,
    required this.candidates,
  });

  final String revision;
  final String selected;
  final List<String> candidates;

  bool matches(NodeSnapshot other) =>
      revision == other.revision && selected == other.selected;

  factory NodeSnapshot.fromMap(Map<String, dynamic> map) => NodeSnapshot(
    revision: map['revision'] as String,
    selected: map['selected'] as String,
    candidates: List<String>.unmodifiable(map['candidates'] as List<dynamic>),
  );
}

final class SelectionChanged implements Exception {
  const SelectionChanged();
}

final class ControllerUnavailable implements Exception {
  const ControllerUnavailable();
}

abstract interface class ProxyController {
  Future<NodeSnapshot> snapshot(int port);

  /// Return only successful candidates, in ascending delay order.
  Future<List<String>> testBatch(
    int port,
    NodeSnapshot current,
    List<String> names,
  );

  Future<NodeSnapshot> select(
    int port,
    NodeSnapshot current,
    String target, {
    required bool restore,
  });

  void cancel();
}

/// The same bundled Python binary runs an isolated, short-lived local IPC
/// adapter. Its dedicated entrypoint receives no user credentials or chat data.
final class MihomoController implements ProxyController {
  MihomoController(this._command);
  final Future<List<String>> Function() _command;
  final _children = <Process>{};
  int _epoch = 0;

  @override
  void cancel() {
    _epoch++;
    for (final child in _children) {
      child.kill(
        Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
      );
    }
  }

  @override
  Future<NodeSnapshot> snapshot(int port) async =>
      NodeSnapshot.fromMap(await _request({'op': 'snapshot', 'port': port}));

  @override
  Future<List<String>> testBatch(
    int port,
    NodeSnapshot current,
    List<String> names,
  ) async {
    final reply = await _request({
      'op': 'test',
      'port': port,
      'revision': current.revision,
      'selected': current.selected,
      'names': names,
    });
    return [
      for (final item in reply['results'] as List<dynamic>)
        if (item case [
          final String name,
          final int ms,
        ] when ms > 0 && ms <= 4000 && names.contains(name))
          name,
    ];
  }

  @override
  Future<NodeSnapshot> select(
    int port,
    NodeSnapshot current,
    String target, {
    required bool restore,
  }) async => NodeSnapshot.fromMap(
    await _request({
      'op': 'select',
      'port': port,
      'revision': current.revision,
      'selected': current.selected,
      'target': target,
      'restore': restore,
    }),
  );

  Future<Map<String, dynamic>> _request(Map<String, Object> data) async {
    final epoch = _epoch;
    Process? child;
    try {
      final argv = await _command();
      if (_epoch != epoch || argv.isEmpty || !File(argv.first).isAbsolute) {
        throw const ControllerUnavailable();
      }
      child = await Process.start(argv.first, [
        ...argv.skip(1),
        '--controller',
      ]);
      _children.add(child);
      if (_epoch != epoch) throw const ControllerUnavailable();
      final timeout = data['op'] == 'test' ? 30 : 12;
      final result = await _exchange(
        child,
        data,
      ).timeout(Duration(seconds: timeout));
      if (_epoch != epoch) throw const ControllerUnavailable();
      if (result['reason'] == 'changed') throw const SelectionChanged();
      if (result['ok'] != true) throw const ControllerUnavailable();
      return result;
    } on SelectionChanged {
      rethrow;
    } on Object {
      throw const ControllerUnavailable();
    } finally {
      if (child != null) {
        _children.remove(child);
        child.kill(
          Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
        );
      }
    }
  }

  Future<Map<String, dynamic>> _exchange(
    Process child,
    Map<String, Object> data,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await Future.wait<void>([
      child.stdout.forEach((chunk) {
        if (bytes.length + chunk.length > 1024 * 1024 + 1) {
          throw const ControllerUnavailable();
        }
        bytes.add(chunk);
      }),
      child.stderr.drain<void>(),
      () async {
        child.stdin.add(utf8.encode('${jsonEncode(data)}\n'));
        await child.stdin.close();
      }(),
      child.exitCode.then((code) {
        if (code != 0) throw const ControllerUnavailable();
      }),
    ], eagerError: true);
    return jsonDecode(utf8.decode(bytes.takeBytes())) as Map<String, dynamic>;
  }
}
