import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:ffi/ffi.dart';

import 'native.dart';

typedef ReleasePower = Future<void> Function();

/// Serializes transitions so a slow Inhibit request cannot outlive a later stop.
/// Each backend requests system sleep prevention only and leaves the display alone.
final class PowerGuard {
  PowerGuard({Future<ReleasePower> Function()? acquire})
    : _acquire = acquire ?? _request;

  final Future<ReleasePower> Function() _acquire;
  Future<void> _pending = Future.value();
  ReleasePower? _release;

  Future<void> setEnabled(bool enabled) {
    final operation = _pending.then((_) async {
      if (enabled) {
        _release ??= await _acquire();
      } else if (_release case final release?) {
        try {
          await release();
        } finally {
          _release = null;
        }
      }
    });
    // Deliver failures to the caller without blocking a future attempt.
    _pending = operation.catchError((Object _) {});
    return operation;
  }

  static Future<ReleasePower> _request() async {
    if (Platform.isWindows) return _windows();
    if (Platform.isMacOS) {
      await macDesktop.invokeMethod<void>('setAwake', true);
      return () => macDesktop.invokeMethod<void>('setAwake', false);
    }
    return _linux();
  }
}

const _portal = 'org.freedesktop.portal.Desktop';
const _timeout = Duration(seconds: 5);

Future<ReleasePower> _linux() async {
  final client = DBusClient.session();
  try {
    final response = await client
        .callMethod(
          destination: _portal,
          path: DBusObjectPath('/org/freedesktop/portal/desktop'),
          interface: 'org.freedesktop.portal.Inhibit',
          name: 'Inhibit',
          values: [
            const DBusString(''),
            const DBusUint32(
              4,
            ), // Suspend only. The separate Idle flag stays off.
            DBusDict.stringVariant({'reason': const DBusString('消息桥正在监听新消息')}),
          ],
          replySignature: DBusSignature('o'),
        )
        .timeout(_timeout);
    final path = response.returnValues.single.asObjectPath();
    return () async {
      try {
        await client
            .callMethod(
              destination: _portal,
              path: path,
              interface: 'org.freedesktop.portal.Request',
              name: 'Close',
            )
            .timeout(_timeout);
      } finally {
        await client.close();
      }
    };
  } catch (_) {
    await client.close();
    throw StateError('当前桌面无法启用防休眠。');
  }
}

// The simple-string member of the Windows REASON_CONTEXT union. Include the
// unused space of the larger detailed-reason member on a 64-bit host.
final class _ReasonContext extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int flags;
  external Pointer<Utf16> reason;
  @Array(16)
  external Array<Uint8> reserved;
}

typedef _RequestNative = Int32 Function(Pointer<Void>, Uint32);
typedef _RequestDart = int Function(Pointer<Void>, int);

/// A process-owned request handle survives Dart isolate thread switches.
ReleasePower _windows() {
  final kernel = DynamicLibrary.open('kernel32.dll');
  final create = kernel
      .lookupFunction<
        Pointer<Void> Function(Pointer<_ReasonContext>),
        Pointer<Void> Function(Pointer<_ReasonContext>)
      >('PowerCreateRequest');
  final setRequest = kernel.lookupFunction<_RequestNative, _RequestDart>(
    'PowerSetRequest',
  );
  final clearRequest = kernel.lookupFunction<_RequestNative, _RequestDart>(
    'PowerClearRequest',
  );
  final close = kernel
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('CloseHandle');

  final handle = using((arena) {
    final context = arena<_ReasonContext>();
    context.ref
      ..version = 0
      ..flags =
          1 // POWER_REQUEST_CONTEXT_SIMPLE_STRING
      ..reason = '消息桥正在监听新消息'.toNativeUtf16(allocator: arena);
    return create(context);
  });
  const systemRequired = 1;
  if (handle == nullptr ||
      handle.address.toSigned(sizeOf<IntPtr>() * 8) == -1) {
    throw StateError('系统拒绝创建防休眠请求。');
  }
  if (setRequest(handle, systemRequired) == 0) {
    close(handle);
    throw StateError('系统拒绝防休眠请求。');
  }
  return () async {
    try {
      clearRequest(handle, systemRequired);
    } finally {
      close(handle);
    }
  };
}
