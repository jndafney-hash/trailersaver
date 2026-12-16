import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:gamepads/gamepads.dart';
import 'package:path_provider/path_provider.dart';

import '../core/log.dart';
import '../services/idle_rules.dart';
import '../services/settings_store.dart';

/// TrailerSaver's own idle timer for Windows, for when Windows' screensaver
/// never kicks in: Winhanced and Xbox's full screen mode keep the display
/// awake, and Windows doesn't count controller use as activity.
///
/// Runs as a hidden copy of the app (`--watch`, started at sign-in): every
/// two seconds it checks keyboard/mouse idle time (GetLastInputInfo) and the
/// controllers (XInput), and starts `trailersaver /s` once nothing has been
/// touched for the "Start after" time while a launcher (not a game) is in
/// front.
abstract final class IdleWatcher {
  static bool get isSupported => Platform.isWindows;

  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _runValue = 'TrailerSaver idle timer';

  /// Starts with Windows from now on, and right away.
  static Future<void> enable() async {
    if (!isSupported) return;
    await register();
    await Process.start(Platform.resolvedExecutable, ['--watch'], mode: ProcessStartMode.detached);
  }

  /// Starts with Windows, from this copy's folder.
  static Future<void> register() async {
    if (!isSupported) return;
    final exe = Platform.resolvedExecutable;
    await Process.run('reg', [
      'add', _runKey, '/v', _runValue, '/t', 'REG_SZ', '/d', '"$exe" --watch', '/f', //
    ]);
  }

  /// No longer starts with Windows; a running watcher sees the setting and
  /// quits within a few seconds.
  static Future<void> disable() async {
    if (!isSupported) return;
    await Process.run('reg', ['delete', _runKey, '/v', _runValue, '/f']);
  }

  /// The `--watch` mode: never returns while the setting is on.
  static Future<void> run() async {
    final dir = await getApplicationSupportDirectory();
    final RandomAccessFile lock;
    try {
      lock = await File('${dir.path}\\idle_watcher.lock').open(mode: FileMode.write);
      await lock.lock(FileLock.exclusive); // one watcher at a time
    } catch (_) {
      exit(0);
    }
    log('Idle timer running');
    final store = SettingsStore();
    var settings = await store.load();
    var lastSettings = DateTime.now();
    final trigger = IdleTrigger();
    final pads = _Pads();
    var padActivity = DateTime.now();
    // Every other controller (PlayStation, Switch Pro, ...) through the
    // same controller support the app uses; XInput above covers Xbox-style
    // pads and handhelds even when GameInput isn't available.
    try {
      Gamepads.normalizedEvents.listen((e) {
        if (e.button != null || e.value.abs() > 0.5) padActivity = DateTime.now();
      });
    } catch (e) {
      log('Controller events unavailable in idle timer', error: e);
    }

    while (true) {
      await Future<void>.delayed(const Duration(seconds: 2));
      final now = DateTime.now();
      if (now.difference(lastSettings) > const Duration(seconds: 10)) {
        settings = await store.load();
        lastSettings = now;
        if (!settings.idleWatcher) {
          log('Idle timer turned off');
          exit(0);
        }
      }
      if (pads.changed()) padActivity = now;
      var idle = _keyboardMouseIdle();
      final sincePad = now.difference(padActivity);
      if (sincePad < idle) idle = sincePad;
      final start = trigger.check(
        idle: idle,
        after: Duration(minutes: settings.screensaverMinutes),
        launcherInFront: isLauncher(_foregroundExe()),
      );
      if (!start) continue;
      log('Idle for ${idle.inMinutes} min: starting trailers');
      try {
        final p = await Process.start(Platform.resolvedExecutable, ['/s']);
        await p.exitCode;
      } catch (e) {
        log('Could not start trailers', error: e);
      }
      padActivity = DateTime.now(); // ended by input
      pads.changed();
    }
  }

  // ── Windows readings ────────────────────────────────────────────────────

  static final _user32 = DynamicLibrary.open('user32.dll');
  static final _kernel32 = DynamicLibrary.open('kernel32.dll');

  static final _getLastInputInfo = _user32
      .lookupFunction<Int32 Function(Pointer<Uint32>), int Function(Pointer<Uint32>)>(
        'GetLastInputInfo',
      );
  static final _getTickCount = _kernel32.lookupFunction<Uint32 Function(), int Function()>(
    'GetTickCount',
  );

  static Duration _keyboardMouseIdle() {
    final info = calloc<Uint32>(2); // LASTINPUTINFO { cbSize, dwTime }
    try {
      info[0] = 8;
      if (_getLastInputInfo(info) == 0) return Duration.zero;
      final ms = (_getTickCount() - info[1]) & 0xFFFFFFFF;
      return Duration(milliseconds: ms);
    } finally {
      calloc.free(info);
    }
  }

  static final _getForegroundWindow = _user32.lookupFunction<IntPtr Function(), int Function()>(
    'GetForegroundWindow',
  );
  static final _getWindowThreadProcessId = _user32
      .lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>(
        'GetWindowThreadProcessId',
      );
  static final _openProcess = _kernel32
      .lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>(
        'OpenProcess',
      );
  static final _closeHandle = _kernel32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
    'CloseHandle',
  );
  static final _queryImageName = _kernel32
      .lookupFunction<
        Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
        int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)
      >('QueryFullProcessImageNameW');

  /// File name of the program whose window is in front, e.g. "winhanced.exe".
  static String? _foregroundExe() {
    final hwnd = _getForegroundWindow();
    if (hwnd == 0) return null;
    final pid = calloc<Uint32>();
    final buf = calloc<Uint16>(1024).cast<Utf16>();
    final len = calloc<Uint32>();
    try {
      _getWindowThreadProcessId(hwnd, pid);
      final h = _openProcess(0x1000, 0, pid.value); // PROCESS_QUERY_LIMITED_INFORMATION
      if (h == 0) return '?'; // e.g. a game running as admin: not a launcher
      try {
        len.value = 1024;
        if (_queryImageName(h, 0, buf, len) == 0) return '?';
        final path = buf.toDartString(length: len.value);
        return path.substring(path.lastIndexOf('\\') + 1);
      } finally {
        _closeHandle(h);
      }
    } finally {
      calloc.free(pid);
      calloc.free(buf);
      calloc.free(len);
    }
  }
}

/// Up to four XInput controllers.
class _Pads {
  final _last = <int, PadState>{};
  late final int Function(int, Pointer<Uint8>)? _getState = () {
    for (final dll in ['xinput1_4.dll', 'xinput9_1_0.dll']) {
      try {
        return DynamicLibrary.open(dll).lookupFunction<
          Uint32 Function(Uint32, Pointer<Uint8>),
          int Function(int, Pointer<Uint8>)
        >('XInputGetState');
      } catch (_) {}
    }
    return null;
  }();

  /// Whether any controller was used since the last call.
  bool changed() {
    final get = _getState;
    if (get == null) return false;
    final s = calloc<Uint8>(16); // XINPUT_STATE
    var any = false;
    try {
      for (var i = 0; i < 4; i++) {
        if (get(i, s) != 0) {
          _last.remove(i);
          continue;
        }
        final g = s + 4;
        final words = g.cast<Uint16>();
        final shorts = (g + 4).cast<Int16>();
        final state = PadState(words[0], g[2], g[3], [shorts[0], shorts[1], shorts[2], shorts[3]]);
        final before = _last[i];
        if (before != null && state.differsFrom(before)) any = true;
        if (before == null || state.differsFrom(before)) _last[i] = state;
      }
    } finally {
      calloc.free(s);
    }
    return any;
  }
}
