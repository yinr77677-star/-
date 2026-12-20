import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// An advisory lock in the current user's support directory. It expires when
/// the process dies. A second launch sends only a wake-up marker; no network
/// listener, passwords, URLs or process arguments are involved.
final class InstanceLock {
  InstanceLock(this.directory);
  final Directory directory;
  RandomAccessFile? _owner;
  Timer? _timer;
  bool _consuming = false;
  void Function()? _releaseInstallerGuard;

  Directory get _wake => Directory('${directory.path}/request-show');

  Future<bool> acquire(Future<void> Function() activate) async {
    await directory.create(recursive: true);
    final lock = File('${directory.path}/instance.lock');
    final handle = await lock.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.exclusive, 0, 1);
    } on FileSystemException catch (error) {
      await handle.close();
      // EAGAIN/EACCES on Unix, ERROR_LOCK_VIOLATION on Windows.
      if (!{11, 13, 35, 33}.contains(error.osError?.errorCode)) rethrow;
      await _wake.create();
      return false;
    }
    try {
      if (Platform.isWindows) {
        _releaseInstallerGuard = _protectWindowsInstaller();
      }
    } catch (_) {
      await handle.close();
      rethrow;
    }
    _owner = handle;
    _timer = Timer.periodic(const Duration(milliseconds: 600), (_) async {
      if (_consuming) return;
      _consuming = true;
      try {
        if (await _wake.exists()) {
          await _wake.delete();
          if (_owner != null) await activate();
        }
      } on FileSystemException {
        // A racing launch or cleanup may have removed the marker.
      } finally {
        _consuming = false;
      }
    });
    return true;
  }

  Future<void> dispose() async {
    _timer?.cancel();
    final owner = _owner;
    _owner = null;
    try {
      await owner?.close();
    } finally {
      _releaseInstallerGuard?.call();
      _releaseInstallerGuard = null;
    }
  }
}

// Inno Setup checks this process-owned object before replacing or removing a
// running client. Do not terminate a listener or write over a live worker.
void Function() _protectWindowsInstaller() {
  final kernel = DynamicLibrary.open('kernel32.dll');
  final create = kernel
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Int32, Pointer<Utf16>),
        Pointer<Void> Function(Pointer<Void>, int, Pointer<Utf16>)
      >('CreateMutexW');
  final close = kernel
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('CloseHandle');
  final handle = using(
    (arena) => create(
      nullptr,
      0,
      'app.messagebridge.desktop.running'.toNativeUtf16(allocator: arena),
    ),
  );
  if (handle == nullptr) throw StateError('无法检查消息桥运行状态。');
  return () {
    close(handle);
  };
}
