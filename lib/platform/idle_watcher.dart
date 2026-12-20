import 'dart:async';
import 'dart:convert';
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

  /// "Start it": closes any idle timer that is stuck (holding the lock
  /// but not checking), including ones left by older versions, then
  /// starts a fresh one. Only used from settings, when no trailers play.
  static Future<void> restart() async {
    if (!isSupported) return;
    final exe = Platform.resolvedExecutable;
    final name = exe.substring(exe.lastIndexOf('\\') + 1);
    await _note('Restart requested from settings');
    try {
      await Process.run('taskkill', [
        '/F', '/FI', 'IMAGENAME eq $name', '/FI', 'PID ne $pid', //
      ]);
    } catch (_) {}
    await Future<void>.delayed(const Duration(seconds: 1));
    await enable();
  }

  static const logFile = 'idle_watcher.log';

  /// Notes what the timer did (started, stopped and why, errors), so the
  /// settings screen can say why it isn't running. Kept short.
  static Future<void> note(String line) async {
    if (!isSupported) return;
    await _note(line);
  }

  static Future<void> _note(String line) async {
    log('Idle timer: $line');
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}\\$logFile');
      var lines = f.existsSync() ? await f.readAsLines() : <String>[];
      if (lines.length > 200) lines = lines.sublist(lines.length - 100);
      lines.add('${DateTime.now().toIso8601String().substring(0, 19)} $line');
      await f.writeAsString('${lines.join('\n')}\n');
    } catch (_) {}
  }

  /// The timer's last few notes, for settings ("why isn't it running?").
  static Future<String?> lastNote() async {
    if (!isSupported) return null;
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}\\$logFile');
      if (!f.existsSync()) return null;
      final lines = (await f.readAsLines()).where((l) => l.trim().isNotEmpty).toList();
      if (lines.isEmpty) return null;
      // The last few, newest last: e.g. window opened → closed: why → ended.
      return lines.sublist(lines.length > 3 ? lines.length - 3 : 0).join('\n');
    } catch (_) {
      return null;
    }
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
    await runZonedGuarded(_run, (e, st) {
      _note('Error: $e');
    });
  }

  static Future<void> _run() async {
    final dir = await getApplicationSupportDirectory();
    final RandomAccessFile lock;
    try {
      lock = await File('${dir.path}\\idle_watcher.lock').open(mode: FileMode.write);
      await lock.lock(FileLock.exclusive); // one watcher at a time
    } catch (_) {
      await _note('Another idle timer is already running (pid $pid quits)');
      exit(0);
    }
    await _note('Started (pid $pid)');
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
      // Only real use counts: a button going down, or a stick/trigger
      // moving a good way. Tiny jitter (drift, sensors) never does.
      final last = <String, double>{};
      Gamepads.normalizedEvents.listen((e) {
        final key = '${e.gamepadId}/${e.button ?? e.axis}';
        final before = last[key];
        last[key] = e.value;
        final moved = e.button != null
            ? (e.value >= 0.5 && (before ?? 0) < 0.5)
            : (before != null && (e.value - before).abs() > 0.35);
        if (moved) padActivity = DateTime.now();
      });
    } catch (e) {
      log('Controller events unavailable in idle timer', error: e);
    }

    while (true) {
      await Future<void>.delayed(const Duration(seconds: 2));
      final now = DateTime.now();
      try {
        if (now.difference(lastSettings) > const Duration(seconds: 10)) {
          settings = await store.load();
          lastSettings = now;
          final stop = File(stopFilePath);
          if (stop.existsSync()) {
            try {
              stop.deleteSync();
            } catch (_) {}
            await _note('Stopped for an update');
            exit(0);
          }
          if (!settings.idleWatcher) {
            await _note('Stopped: turned off in settings');
            exit(0);
          }
        }
        if (pads.changed()) padActivity = now;
        var idle = _keyboardMouseIdle();
        final sincePad = now.difference(padActivity);
        if (sincePad < idle) idle = sincePad;
        final front = _foregroundExe();
        final launcher = isLauncher(front);
        final after = Duration(minutes: settings.screensaverMinutes);
        final start = trigger.check(idle: idle, after: after, launcherInFront: launcher);
        _status(dir, {
          'time': now.toIso8601String(),
          'idleSeconds': idle.inSeconds,
          'afterSeconds': after.inSeconds,
          'keyboardMouseIdleSeconds': _keyboardMouseIdle().inSeconds,
          'controllerIdleSeconds': sincePad.inSeconds,
          'front': front,
          'launcher': launcher,
          if (start) 'started': now.toIso8601String(),
        });
        if (!start) continue;
        await _note('Idle for ${idle.inMinutes} min: starting trailers');
        final began = DateTime.now();
        final p = await Process.start(Platform.resolvedExecutable, ['/s']);
        final code = await p.exitCode;
        await _note(
          'Trailers ended after ${DateTime.now().difference(began).inSeconds} s (exit code $code)',
        );
        padActivity = DateTime.now(); // ended by input
        pads.changed();
      } catch (e) {
        // One bad check must not stop the timer.
        await _note('Error while checking: $e');
      }
    }
  }

  static const statusFile = 'idle_status.json';

  /// Created by an update to make the running timer quit (it holds the
  /// program files open).
  static String get stopFilePath =>
      '${Directory.systemTemp.path}\\TrailerSaver-update\\idle_watcher.stop';

  /// What the timer sees, for the settings screen (rewritten each check).
  static void _status(Directory dir, Map<String, Object?> s) {
    try {
      final f = File('${dir.path}\\$statusFile');
      if (s['started'] == null) {
        // Keep the time it last started the trailers.
        try {
          final old = jsonDecode(f.readAsStringSync());
          if (old is Map && old['started'] != null) s['started'] = old['started'];
        } catch (_) {}
      }
      f.writeAsStringSync(jsonEncode(s));
    } catch (_) {}
  }

  /// When Windows turns the screen off by itself, in seconds: (plugged
  /// in, on battery); 0 = never, null = unknown. If that comes before the
  /// "Start after" time, the trailers can't be seen.
  static Future<(int?, int?)> screenOffSeconds() async {
    if (!isSupported) return (null, null);
    try {
      final r = await Process.run('powercfg', ['/q', 'SCHEME_CURRENT', 'SUB_VIDEO', 'VIDEOIDLE']);
      final out = '${r.stdout}';
      int? read(String kind) {
        final m = RegExp('Current $kind Power Setting Index:\\s*0x([0-9a-fA-F]+)').firstMatch(out);
        return m == null ? null : int.parse(m.group(1)!, radix: 16);
      }

      return (read('AC'), read('DC'));
    } catch (_) {
      return (null, null);
    }
  }

  /// The timer's latest status, or null if it isn't running.
  static Future<Map<String, Object?>?> status() async {
    if (!isSupported) return null;
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}\\$statusFile');
      if (!f.existsSync()) return null;
      final m = jsonDecode(await f.readAsString());
      if (m is! Map<String, Object?>) return null;
      final t = DateTime.tryParse('${m['time']}');
      if (t == null || DateTime.now().difference(t) > const Duration(seconds: 30)) return null;
      return m;
    } catch (_) {
      return null;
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

  /// Full path of the program whose window is in front.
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
        return buf.toDartString(length: len.value);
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
