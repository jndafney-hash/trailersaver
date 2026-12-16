import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../core/log.dart';
import '../core/result.dart';

/// Registers TrailerSaver as the Windows screensaver for the current user.
///
/// A Windows screensaver is just a program renamed `.scr` that understands
/// `/s` (run), `/c` (settings) and `/p` (preview). Windows starts the file
/// named in `HKCU\Control Panel\Desktop\SCRNSAVE.EXE` after the idle
/// timeout. The `.scr` must stay next to the app's DLLs and `data` folder,
/// so we point Windows at the copy in the app's own folder.
class WindowsScreensaver {
  static bool get isSupported => Platform.isWindows;

  static const _desktopKey = r'HKCU\Control Panel\Desktop';
  static const _spiSetScreenSaveTimeout = 0x000F;
  static const _spiSetScreenSaveActive = 0x0011;
  static const _spifUpdateAndBroadcast = 0x01 | 0x02;

  /// The `.scr` next to the running program, created from the `.exe` if the
  /// zip didn't include one (e.g. a developer build).
  static Future<File> _scrFile() async {
    final exe = File(Platform.resolvedExecutable);
    if (exe.path.toLowerCase().endsWith('.scr')) return exe;
    final scr = File('${exe.parent.path}\\TrailerSaver.scr');
    if (!await scr.exists() || (await scr.length()) != (await exe.length())) {
      await exe.copy(scr.path);
    }
    return scr;
  }

  /// Makes TrailerSaver the screensaver, starting after [idleMinutes].
  static Future<Result<String>> install({required int idleMinutes}) async {
    if (!isSupported) {
      return const Err(Failure(FailureKind.invalidInput, 'Only available on Windows.'));
    }
    try {
      final scr = await _scrFile();
      final path = shortPath(scr.path);
      await _reg(['add', _desktopKey, '/v', 'SCRNSAVE.EXE', '/t', 'REG_SZ', '/d', path, '/f']);
      // These two also tell running Windows about the change right away.
      _spi(_spiSetScreenSaveTimeout, idleMinutes * 60);
      _spi(_spiSetScreenSaveActive, 1);
      log('Installed screensaver $path, $idleMinutes min');
      return Ok(path);
    } catch (e) {
      log('Screensaver install failed', error: e);
      return Err(Failure(FailureKind.invalidInput, 'Could not set the screensaver: $e'));
    }
  }

  /// Turns the Windows screensaver off (doesn't touch other settings).
  static Future<Result<void>> disable() async {
    if (!isSupported) return const Ok(null);
    try {
      _spi(_spiSetScreenSaveActive, 0);
      await _reg(['delete', _desktopKey, '/v', 'SCRNSAVE.EXE', '/f']);
      return const Ok(null);
    } catch (e) {
      return Err(Failure(FailureKind.invalidInput, 'Could not turn the screensaver off: $e'));
    }
  }

  /// The screensaver Windows will start (SCRNSAVE.EXE), or null.
  static Future<String?> currentPath() async {
    if (!isSupported) return null;
    final r = await Process.run('reg', ['query', _desktopKey, '/v', 'SCRNSAVE.EXE']);
    if (r.exitCode != 0) return null;
    final m = RegExp(
      r'SCRNSAVE\.EXE\s+REG_SZ\s+(.+)',
      caseSensitive: false,
    ).firstMatch('${r.stdout}');
    return m?.group(1)?.trim();
  }

  /// Opens Windows' own Screen Saver Settings dialog.
  static Future<void> openWindowsSettings() async {
    if (!isSupported) return;
    await Process.start('control.exe', ['desk.cpl,,@screensaver'], mode: ProcessStartMode.detached);
  }

  static Future<void> _reg(List<String> args) async {
    final r = await Process.run('reg', args);
    if (r.exitCode != 0) throw 'reg ${args.first} failed: ${r.stderr}'.trim();
  }

  static void _spi(int action, int param) {
    final user32 = DynamicLibrary.open('user32.dll');
    final fn = user32
        .lookupFunction<
          Int32 Function(Uint32, Uint32, Pointer<Void>, Uint32),
          int Function(int, int, Pointer<Void>, int)
        >('SystemParametersInfoW');
    if (fn(action, param, nullptr, _spifUpdateAndBroadcast) == 0) {
      throw 'SystemParametersInfo($action) failed';
    }
  }

  /// Windows is most reliable with a space-free (8.3) path for SCRNSAVE.EXE.
  static String shortPath(String longPath) {
    if (!longPath.contains(' ')) return longPath;
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final fn = kernel32
        .lookupFunction<
          Uint32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
          int Function(Pointer<Utf16>, Pointer<Utf16>, int)
        >('GetShortPathNameW');
    final input = longPath.toNativeUtf16();
    final output = calloc<Uint16>(1024).cast<Utf16>();
    try {
      final len = fn(input, output, 1024);
      return len > 0 && len < 1024 ? output.toDartString() : longPath;
    } finally {
      calloc.free(input);
      calloc.free(output);
    }
  }
}
