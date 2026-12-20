import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:message_bridge/desktop/desktop.dart';
import 'package:message_bridge/desktop/native.dart';
import 'package:message_bridge/desktop/power.dart';
import 'package:message_bridge/desktop/single_instance.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'platform-keyring adapter uses opaque labels and preserves isolation',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final store = SecureStore();
      await store.write('account-alpha', 'mock-alpha');
      await store.write('account-beta', 'mock-beta');
      final persisted = await const FlutterSecureStorage().readAll();
      expect(persisted.keys, hasLength(2));
      for (final key in persisted.keys) {
        expect(key, startsWith('app.messagebridge.desktop.v1.'));
        expect(key, isNot(contains('account')));
      }
      await store.delete('account-alpha');
      expect(await store.read('account-alpha'), isNull);
      expect(await store.read('account-beta'), 'mock-beta');
    },
  );

  test(
    'prevent sleep is acquired once and released even on an early stop',
    () async {
      final pending = Completer<ReleasePower>();
      var calls = 0, releases = 0;
      final power = PowerGuard(
        acquire: () {
          calls++;
          return pending.future;
        },
      );
      final work = [
        power.setEnabled(true),
        power.setEnabled(true),
        power.setEnabled(false),
        power.setEnabled(false),
      ];
      pending.complete(() async {
        releases++;
      });
      await Future.wait(work);
      expect(calls, 1);
      expect(releases, 1);
    },
  );

  test('a denied power request does not corrupt the next start', () async {
    var calls = 0, releases = 0;
    final power = PowerGuard(
      acquire: () async {
        if (++calls == 1) throw StateError('denied');
        return () async {
          releases++;
        };
      },
    );
    await expectLater(power.setEnabled(true), throwsStateError);
    await power.setEnabled(true);
    await power.setEnabled(false);
    expect(releases, 1);
  });

  test('XDG startup sanitizes paths and quotes shell-sensitive characters', () {
    final entry = loginDesktopEntry(r'/opt/消息桥 test/a%b$z');
    expect(entry, contains(r'Exec="/opt/消息桥 test/a%%b\\$z"'));
    expect(entry, contains('Terminal=false'));
    expect(
      () => loginDesktopEntry('/tmp/name\nExec=other'),
      throwsFormatException,
    );
    expect(() => loginDesktopEntry('relative/path'), throwsFormatException);
  });

  test('tray status follows the visible lifecycle', () {
    expect(trayIndicator('已连接', running: true), '🟢');
    expect(trayIndicator('正在重连', running: true), '🟠');
    expect(trayIndicator('切换失败', running: true), '🔴');
    expect(trayIndicator('已暂停', running: false), '⚪');
  });

  test(
    'single-instance owner receives a wake marker and releases its lock',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'message-bridge ',
      );
      final owner = InstanceLock(directory);
      final wake = Completer<void>();
      try {
        expect(
          await owner.acquire(() async {
            wake.complete();
          }),
          isTrue,
        );
        await Directory('${directory.path}/request-show').create();
        await wake.future.timeout(const Duration(seconds: 4));
        expect(
          await Directory('${directory.path}/request-show').exists(),
          isFalse,
        );
      } finally {
        await owner.dispose();
        await directory.delete(recursive: true);
      }
    },
  );
}
