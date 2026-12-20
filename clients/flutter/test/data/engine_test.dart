import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:message_bridge/data/engine.dart';
import 'package:message_bridge/data/repository.dart';
import 'package:message_bridge/data/runtime.dart';

void main() {
  test('split UTF-8 and CRLF frames, even across byte boundaries', () async {
    final input = utf8.encode(
      '{"event":"login","name":"示例"}\r\n{"event":"online"}\n',
    );
    final packets = await decodeFrames(
      Stream.fromIterable(input.map((c) => [c])),
    ).toList();
    expect(packets, [
      {'event': 'login', 'name': '示例'},
      {'event': 'online'},
    ]);
  });

  test('invalid, truncated or unbounded frames fail closed', () async {
    for (final invalid in [
      utf8.encode('{"event":1}\n'),
      [0xff, 10],
      utf8.encode('{}'),
      List.filled(128 * 1024 + 1, 32),
    ]) {
      await expectLater(
        decodeFrames(Stream.value(invalid)).toList(),
        throwsA(isA<EngineFailure>()),
      );
    }
  });

  test('a cancellation during launch prevents first request', () async {
    final ready = Completer<List<String>>();
    var apps = 0;
    final engine = PipeEngine(() {
      apps++;
      return ready.future;
    });
    final tasks = EngineTasks(engine);
    final wait = tasks.execute({'cmd': 'test'}, 'tested');
    await Future<void>.delayed(Duration.zero);
    expect(apps, 1);
    await tasks.cancel('test');
    ready.complete([Platform.resolvedExecutable]);
    await expectLater(
      wait,
      throwsA(isA<EngineFailure>().having((e) => e.code, 'code', 'cancelled')),
    );
  });

  test('account day rollover preserves last success and caps journal', () {
    final store = Preferences();
    final now = DateTime(2026, 6, 8);
    store.day = now;
    store.lastDelivery = now;
    store.delivered = 9;
    store.failed = 1;
    for (var i = 0; i < 225; i++) {
      store.record('提醒 $i');
    }
    store.rollover(now.add(const Duration(days: 1)));
    expect(store.delivered + store.failed, 0);
    expect(store.lastDelivery, now);
    expect(store.logs, hasLength(200));
    expect(store.logs.first.title, '提醒 224');
  });

  test('configuration rejects extra fields and webhook prefix tricks', () {
    expect(AppKeys.parse({'api_id': 0, 'api_hash': ''}), isNull);
    expect(
      AppKeys.parse({'api_id': 1, 'api_hash': 'a' * 32, 'session': 'dummy'}),
      isNull,
    );
    expect(AppKeys.parse({'api_id': 1, 'api_hash': 'a' * 32}), isNotNull);
    const hook =
        'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=testing-only';
    expect(BridgeRepository.validHook(hook), isTrue);
    for (final url in [
      hook.replaceFirst('https:', 'http:'),
      '$hook&x=1',
      '$hook#',
      '$hook${"x" * 514}',
      hook.replaceFirst('.com/', '.com.example/'),
    ]) {
      expect(BridgeRepository.validHook(url), isFalse);
    }
  });

  final python = Platform.environment['MB_TEST_PYTHON'];
  if (python != null) {
    test('actual child process uses pipes without a valid login', () async {
      final script = File('../../engine/bridge.py').absolute.path;
      final engine = PipeEngine(() async => [python, '-I', '-B', script]);
      final worker = await engine.launch({
        'cmd': 'logout',
        'expected_user_id': 0,
      });
      try {
        final event = await worker.events.first.timeout(
          const Duration(seconds: 20),
        );
        expect(event['event'], 'error');
        expect(event['code'], 'config');
      } finally {
        await worker.stop();
      }
      final waiting = await engine.launch({'cmd': 'invalid'});
      await waiting.stop();
      await waiting.stop();
    });
  }
}
