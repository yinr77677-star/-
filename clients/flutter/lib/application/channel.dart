import 'dart:async';
import '../data/engine.dart';
import '../data/repository.dart';

/// Only one long-lived operation may own the Telegram session. Replacing
/// an operation invalidates its pending callbacks before the next await.
class AccountChannel {
  AccountChannel(this._engine);
  final Engine _engine;
  final _queue = SerialQueue();
  Worker? _child;
  StreamSubscription<Packet>? _subscription;
  int _generation = 0;
  bool get connected => _child != null;
  Future<void> send(Packet value) async {
    final child = _child;
    if (child == null) throw const EngineFailure('closed');
    await child.send(value);
  }

  Future<void> _close() async {
    final child = _child;
    _child = null;
    final subscription = _subscription;
    _subscription = null;
    await child?.stop();
    await subscription?.cancel();
  }

  Future<void> stop() {
    _generation++;
    return _queue.run(_close);
  }

  Future<void> start(
    Packet config,
    void Function(Packet) event,
    void Function() exited,
  ) {
    final id = ++_generation;
    return _queue.run(() async {
      await _close();
      if (id != _generation) return;
      final child = await _engine.launch(
        config,
        cancelled: () => _generation != id,
      );
      if (id != _generation) {
        await child.stop();
        return;
      }
      _child = child;
      void end() {
        if (id != _generation) return;
        _generation++;
        unawaited(_queue.run(_close).catchError((Object _) {}));
        exited();
      }

      _subscription = child.events.listen(
        (value) {
          if (id == _generation) event(value);
        },
        onDone: end,
        onError: (Object _) => end(),
        cancelOnError: true,
      );
    });
  }
}
