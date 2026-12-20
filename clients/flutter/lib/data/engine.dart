import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef Packet = Map<String, dynamic>;
typedef EngineCommand = Future<List<String>> Function();

/// Only internal classifications cross this boundary, never engine output.
final class EngineFailure implements Exception {
  const EngineFailure(this.code);
  final String code;
}

abstract interface class Worker {
  Stream<Packet> get events;
  Future<void> send(Packet value);
  Future<void> stop();
}

abstract interface class Engine {
  Future<Worker> launch(Packet request, {bool Function()? cancelled});
}

/// JSON over standard streams. Each process has exactly one primary request.
final class PipeEngine implements Engine {
  PipeEngine(this.command);
  final EngineCommand command;

  @override
  Future<Worker> launch(Packet request, {bool Function()? cancelled}) async {
    final args = await command();
    if (args.isEmpty ||
        !File(args.first).isAbsolute ||
        !await File(args.first).exists()) {
      throw const EngineFailure('missing');
    }
    if (cancelled?.call() == true) throw const EngineFailure('cancelled');
    final process = await Process.start(
      args.first,
      args.skip(1).toList(),
      runInShell: false,
      environment: const {'PYTHONUTF8': '1', 'PYTHONNOUSERSITE': '1'},
    );
    final worker = _ProcessWorker(process);
    try {
      if (cancelled?.call() == true) throw const EngineFailure('cancelled');
      await worker.send(request);
      return worker;
    } catch (_) {
      await worker.stop();
      throw const EngineFailure('pipe');
    }
  }
}

/// Split bytes before decoding so malformed input cannot grow an unbounded line.
Stream<Packet> decodeFrames(Stream<List<int>> source) async* {
  final frame = BytesBuilder(copy: true);
  await for (final bytes in source) {
    var start = 0;
    for (var i = 0; i <= bytes.length; i++) {
      if (i != bytes.length && bytes[i] != 10) continue;
      if (frame.length + i - start > 128 * 1024) {
        throw const EngineFailure('protocol');
      }
      frame.add(bytes.sublist(start, i));
      if (i == bytes.length) break;
      start = i + 1;
      final line = frame.takeBytes();
      if (line.isEmpty) continue;
      try {
        final decoded = jsonDecode(utf8.decode(line));
        if (decoded is! Packet || decoded['event'] is! String) {
          throw const EngineFailure('protocol');
        }
        yield decoded;
      } on FormatException {
        throw const EngineFailure('protocol');
      }
    }
  }
  if (frame.isNotEmpty) throw const EngineFailure('protocol');
}

class _ProcessWorker implements Worker {
  _ProcessWorker(this._process) {
    // Do not keep or log stderr. It can contain non-public exception details.
    unawaited(_process.stderr.drain<void>().catchError((Object _) {}));
    unawaited(_process.stdin.done.catchError((Object _) {}));
  }
  final Process _process;
  Future<void> _writes = Future.value();
  Future<void>? _stopping;

  @override
  late final Stream<Packet> events = decodeFrames(_process.stdout);

  @override
  Future<void> send(Packet value) {
    if (_stopping != null) throw const EngineFailure('closed');
    final line = utf8.encode(jsonEncode(value));
    if (line.length >= 60000) throw const EngineFailure('size');
    final write = _writes.then((_) async {
      _process.stdin.add([...line, 10]);
      await _process.stdin.flush().timeout(const Duration(seconds: 4));
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  @override
  Future<void> stop() => _stopping ??= _close();

  Future<void> _close() async {
    try {
      await send({'cmd': 'stop'}).timeout(const Duration(milliseconds: 500));
      await _process.stdin.close().timeout(const Duration(milliseconds: 500));
    } catch (_) {
      // Child may already have exited or closed its control pipe.
    }
    try {
      await _process.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      _process.kill(
        Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
      );
      await _process.exitCode.timeout(const Duration(seconds: 2));
    }
  }
}

/// Short operations have an independent worker. Never share login/run pipes.
class EngineTasks {
  EngineTasks(this.engine);
  final Engine engine;
  final _active = <String, Worker>{};
  final _generation = <String, int>{};

  Future<void> cancel(String key) async {
    _generation[key] = (_generation[key] ?? 0) + 1;
    await _active.remove(key)?.stop();
  }

  Future<void> cancelAll() =>
      Future.wait([..._generation.keys].map(cancel)).then((_) {});

  Future<Packet> execute(
    Packet request,
    String expected, {
    int seconds = 50,
  }) async {
    final key = request['cmd'] as String;
    final ticket = (_generation[key] ?? 0) + 1;
    _generation[key] = ticket;
    await _active.remove(key)?.stop();
    if (_generation[key] != ticket) throw const EngineFailure('cancelled');
    final child = await engine.launch(
      request,
      cancelled: () => _generation[key] != ticket,
    );
    try {
      if (_generation[key] != ticket) throw const EngineFailure('cancelled');
      _active[key] = child;
      final result = await child.events.first.timeout(
        Duration(seconds: seconds),
      );
      if (_generation[key] != ticket) throw const EngineFailure('cancelled');
      if (result['event'] != expected) {
        throw EngineFailure(result['code'] as String? ?? 'protocol');
      }
      return result;
    } finally {
      if (_active[key] == child) _active.remove(key);
      await child.stop();
    }
  }
}
