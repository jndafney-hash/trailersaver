import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Is this device running on battery right now?
abstract final class Power {
  /// True when unplugged. Desktops (no battery) and unknown states count as
  /// plugged in. Android support comes with the Android version.
  static bool onBattery() {
    if (!Platform.isWindows) return false;
    final status = calloc<Uint8>(12); // SYSTEM_POWER_STATUS
    try {
      final k32 = DynamicLibrary.open('kernel32.dll');
      final get = k32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>(
          'GetSystemPowerStatus');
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
