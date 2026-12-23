import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../core/log.dart';
import 'monitors.dart';

/// Plays trailers on more than one monitor by starting one extra copy of
/// TrailerSaver per extra monitor (`--play --child --monitor=… --parent=…`).
/// Each copy shuffles on its own. They all stop together: when the main
/// one stops it closes the others, and when an extra one stops (mouse moved
/// or clicked over it) the main one is told and stops everything.
class ExtraMonitors {
  /// Exit code an extra copy uses after launching a game.
  static const launchedExitCode = 3;

  final _running = <Process>[];
  final _closing = <Process>{};

  bool get active => _running.isNotEmpty;

  /// [onEnded] runs once if an extra copy stops by itself; [launched] says
  /// whether it started a game.
  Future<void> start(
    List<Monitor> monitors, {
    required void Function(bool launched) onEnded,
  }) async {
    var reported = false;
    for (final m in monitors) {
      try {
        final p = await Process.start(Platform.resolvedExecutable, [
          '--play',
          '--child',
          '--monitor=${m.id}',
          '--parent=$pid',
        ]);
        p.stdout.drain<void>();
        p.stderr.drain<void>();
        _running.add(p);
        p.exitCode.then((code) {
          _running.remove(p);
          if (_closing.remove(p) || reported) return;
          reported = true;
          onEnded(code == launchedExitCode);
        });
      } catch (e) {
        log('Could not start player on ${m.id}', error: e);
      }
    }
  }

  void stopAll() {
    for (final p in [..._running]) {
      _closing.add(p);
      p.kill();
    }
  }

  /// For an extra copy: quit if the main TrailerSaver disappears (crashed or
  /// was closed some other way), so no orphan windows stay on screen.
  static void exitWhenParentGone(int parentPid) {
    if (!Platform.isWindows) return;
    Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_alive(parentPid)) exit(0);
    });
  }

  static bool _alive(int pid) {
    try {
      final k32 = DynamicLibrary.open('kernel32.dll');
      final open = k32
          .lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>(
            'OpenProcess',
          );
      final getExit = k32
          .lookupFunction<
            Int32 Function(IntPtr, Pointer<Uint32>),
            int Function(int, Pointer<Uint32>)
          >('GetExitCodeProcess');
      final close = k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
      const queryLimitedInformation = 0x1000;
      const stillActive = 259;
      final handle = open(queryLimitedInformation, 0, pid);
      if (handle == 0) return false;
      final code = calloc<Uint32>();
      try {
        return getExit(handle, code) != 0 && code.value == stillActive;
      } finally {
        calloc.free(code);
        close(handle);
      }
    } catch (_) {
      return true; // can't tell: don't quit
    }
  }
}
