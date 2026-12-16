import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'android_bridge.dart';

/// Is this device running on battery right now?
abstract final class Power {
  static bool _androidOnBattery = false;
  static Timer? _watch;

  /// Android: keep the plugged-in state fresh (the check is asynchronous
  /// there, so it's polled once a minute rather than asked each time).
  static void startWatching() {
    if (!Platform.isAndroid || _watch != null) return;
    Future<void> check() async {
      final charging = await AndroidBridge.isCharging();
      if (charging != null) _androidOnBattery = !charging;
    }

    check();
    _watch = Timer.periodic(const Duration(minutes: 1), (_) => check());
  }

  /// True when unplugged. Desktops (no battery) and unknown states count as
  /// plugged in.
  static bool onBattery() {
    if (Platform.isAndroid) return _androidOnBattery;
    if (!Platform.isWindows) return false;
    final status = calloc<Uint8>(12); // SYSTEM_POWER_STATUS
    try {
      final k32 = DynamicLibrary.open('kernel32.dll');
      final get = k32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>(
        'GetSystemPowerStatus',
      );
      if (get(status) == 0) return false;
      final acLine = status[0]; // 0 = battery, 1 = plugged in, 255 = unknown
      final batteryFlag = status[1]; // 128 = no battery
      return acLine == 0 && batteryFlag != 128;
    } catch (_) {
      return false;
    } finally {
      calloc.free(status);
    }
  }
}
