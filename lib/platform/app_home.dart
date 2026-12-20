import 'dart:io';

import '../core/app_version.dart';
import '../core/log.dart';
import '../services/settings_store.dart';
import 'app_updater.dart';
import 'window.dart';
import 'idle_watcher.dart';
import 'windows_screensaver.dart';

/// TrailerSaver's one permanent folder on Windows:
/// `%LOCALAPPDATA%\Programs\TrailerSaver`. Updates go there, the Start menu
/// and desktop shortcuts, screensaver and idle timer point there, and any
/// other copy (an old download, a Winhanced shortcut to it, the zip
/// folder) just opens the newest TrailerSaver from there. So whichever
/// trailersaver.exe you open, you get the latest version.
abstract final class AppHome {
  static bool get _applies => Platform.isWindows && AppVersion.build > 0;

  static Directory? get dir {
    final local = Platform.environment['LOCALAPPDATA'];
    return local == null ? null : Directory('$local\\Programs\\TrailerSaver');
  }

  static bool get runningFromHome {
    final home = dir;
    if (home == null) return false;
    return _same(AppUpdater.installDir.path, home.path);
  }

  /// Same folder, however Windows spells it (case, \\?\ prefix, trailing
  /// slash, links).
  static bool _same(String a, String b) {
    String norm(String p) {
      var s = p;
      try {
        s = Directory(p).resolveSymbolicLinksSync();
      } catch (_) {}
      s = s.replaceAll('/', '\\');
      if (s.startsWith('\\\\?\\')) s = s.substring(4);
      while (s.endsWith('\\')) {
        s = s.substring(0, s.length - 1);
      }
      return s.toLowerCase();
    }

    return norm(a) == norm(b);
  }

  /// Set on a copy started by [handOver], so it never hands over again
  /// (no endless loop if something about the folder is unexpected).
  static const _handedOver = 'TRAILERSAVER_HANDED_OVER';
  static const handedOverVar = _handedOver;

  /// Set on an unpacked update started by the old version (its pid): the
  /// new version waits for it to quit, then copies itself into the home
  /// folder.
  static const finishUpdateVar = 'TRAILERSAVER_FINISH_UPDATE';

  /// Every start, before anything else can go wrong (shown under
  /// Troubleshooting): which file Windows ran and with what.
  static void noteStart(List<String> args) {
    if (!Platform.isWindows) return;
    _note('Launched ${Platform.resolvedExecutable} ${args.join(' ')} (build ${AppVersion.build})');
  }

  /// Opens TrailerSaver's settings in a new copy (Windows; from the
  /// screensaver, which has none). False if that isn't possible here.
  static Future<bool> openSettingsWindow() async {
    if (!Platform.isWindows) return false;
    try {
      AppWindow.noteWindowsBeforeLaunch();
      await Process.start(Platform.resolvedExecutable, const [], mode: ProcessStartMode.detached);
      return true;
    } catch (e) {
      _note('Could not open settings: $e');
      return false;
    }
  }

  /// The last [count] startup notes.
  static List<String> startNotes([int count = 15]) {
    if (!Platform.isWindows) return const [];
    try {
      final f = File('${Directory.systemTemp.path}\\TrailerSaver-update\\start.log');
      if (!f.existsSync()) return const [];
      final lines = f.readAsLinesSync().where((l) => l.trim().isNotEmpty).toList();
      return lines.length > count ? lines.sublist(lines.length - count) : lines;
    } catch (_) {
      return const [];
    }
  }

  /// Notes for troubleshooting: %TEMP%\TrailerSaver-update\start.log.
  static void _note(String text) {
    try {
      final d = Directory('${Directory.systemTemp.path}\\TrailerSaver-update')
        ..createSync(recursive: true);
      final f = File('${d.path}\\start.log');
      if (f.existsSync() && f.lengthSync() > 64 * 1024) f.deleteSync();
      f.writeAsStringSync('${DateTime.now().toIso8601String()} $text\n', mode: FileMode.append);
    } catch (_) {}
  }

  /// Version installed in the home folder (0 = none).
  static int _homeBuild(Directory home) {
    try {
      if (!File('${home.path}\\trailersaver.exe').existsSync()) return 0;
      return int.tryParse(File('${home.path}\\build.txt').readAsStringSync().trim()) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Called first thing. Returns true if this copy should quit because the
  /// home folder's TrailerSaver takes over (with the same [args]).
  static Future<bool> handOver(List<String> args) async {
    if (!_applies) return false;
    final home = dir;
    if (home == null) return false;
    if (runningFromHome) {
      _noteBuild(home);
      _cleanOldFiles(home);
      return false;
    }
    if ((Platform.environment[_handedOver] ?? '').isNotEmpty) {
      // Started by another copy yet not in the home folder: never pass it
      // on again, just open here.
      _note('Handed over but running from ${AppUpdater.installDir.path}; opening here');
      return false;
    }
    final installed = _homeBuild(home);
    try {
      if (installed >= AppVersion.build) {
        // The home copy is as new or newer: open that instead.
        await Process.start(
          '${home.path}\\trailersaver.exe',
          args,
          mode: ProcessStartMode.detached,
          environment: {_handedOver: '1'},
        );
        _note(
          'Build ${AppVersion.build} in ${AppUpdater.installDir.path}: '
          'opened build $installed in ${home.path}',
        );
        return true;
      }
      // This copy is newer (or the first one): it becomes the home copy.
      // Copied right here (nothing else needed); if anything goes wrong,
      // this copy just opens where it is.
      final updating = (Platform.environment[finishUpdateVar] ?? '').isNotEmpty;
      if (updating) _stopHomeCopies(home);
      var copied = _copyInto(home);
      // The old version (or the idle timer) may take a moment to let go.
      for (var i = 0; updating && copied != null && i < 30; i++) {
        sleep(const Duration(seconds: 1));
        copied = _copyInto(home);
      }
      if (updating) {
        AppUpdater.writeResult(
          copied == null ? 'UPDATED to build ${AppVersion.build}' : 'FAILED: $copied',
        );
      }
      if (copied != null) {
        _note(
          'Could not copy build ${AppVersion.build} to ${home.path}: $copied; '
          'opening from ${AppUpdater.installDir.path}',
        );
        return false;
      }
      File('${home.path}\\build.txt').writeAsStringSync('${AppVersion.build}');
      await Process.start(
        '${home.path}\\trailersaver.exe',
        args,
        mode: ProcessStartMode.detached,
        environment: {_handedOver: '1'},
      );
      _note(
        'Copied build ${AppVersion.build} from ${AppUpdater.installDir.path} to '
        '${home.path} and opened it',
      );
      return true;
    } catch (e) {
      _note('Could not use ${home.path}: $e');
      return false;
    }
  }

  /// Asks TrailerSaver copies running from [home] to quit: the idle timer
  /// stops when it sees this file (it restarts with the new version).
  static void _stopHomeCopies(Directory home) {
    try {
      File(IdleWatcher.stopFilePath).writeAsStringSync('update');
    } catch (_) {}
  }

  /// Copies this copy's whole folder into [home]. Null = done, else why not
  /// (e.g. a file there is in use by another TrailerSaver).
  static String? _copyInto(Directory home) {
    try {
      final from = AppUpdater.installDir;
      home.createSync(recursive: true);
      for (final e in from.listSync(recursive: true, followLinks: false)) {
        final rel = e.path.substring(from.path.length).replaceAll(RegExp(r'^[\\/]+'), '');
        if (rel.isEmpty || rel.toLowerCase() == 'build.txt') continue;
        final dest = '${home.path}\\$rel';
        if (e is Directory) {
          Directory(dest).createSync(recursive: true);
        } else if (e is File) {
          File(dest).parent.createSync(recursive: true);
          _replaceFile(e, dest);
        }
      }
      if (!File('${home.path}\\trailersaver.exe').existsSync()) return 'trailersaver.exe missing';
      return null;
    } catch (e) {
      return '$e';
    }
  }

  /// Puts [from] at [dest]. Windows won't copy over an existing file, and
  /// a file in use (a running copy's DLLs) can't be deleted, but it can be
  /// renamed: so copy beside it, move the old one aside, then swap.
  static void _replaceFile(File from, String dest) {
    final fresh = File('$dest.new');
    if (fresh.existsSync()) fresh.deleteSync();
    from.copySync(fresh.path);
    final old = File(dest);
    if (old.existsSync()) {
      try {
        old.deleteSync();
      } catch (_) {
        old.renameSync('$dest.old-${DateTime.now().millisecondsSinceEpoch}');
      }
    }
    fresh.renameSync(dest);
  }

  /// Removes files an earlier update moved aside (once nothing uses them).
  static void _cleanOldFiles(Directory home) {
    try {
      for (final e in home.listSync(recursive: true, followLinks: false)) {
        if (e is File && RegExp(r'\.(old-\d+|new)$').hasMatch(e.path)) {
          try {
            e.deleteSync();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static void _noteBuild(Directory home) {
    try {
      final f = File('${home.path}\\build.txt');
      final text = '${AppVersion.build}';
      if (!f.existsSync() || f.readAsStringSync().trim() != text) f.writeAsStringSync(text);
    } catch (_) {}
  }

  /// Once settings are loaded (home copy only): shortcuts, and make the
  /// screensaver and idle timer point at this folder.
  static Future<void> settle(Settings settings) async {
    if (!_applies || !runningFromHome) return;
    final home = dir!;
    final exe = '${home.path}\\trailersaver.exe';
    try {
      final marker = File('${home.path}\\shortcuts.done');
      if (!marker.existsSync()) {
        await _shortcuts(exe);
        marker.writeAsStringSync('ok');
      }
      if (settings.idleWatcher) {
        await IdleWatcher.register();
        // Not running (e.g. it stopped for an update): start it again.
        if (await IdleWatcher.status() == null) {
          await Process.start(exe, ['--watch'], mode: ProcessStartMode.detached);
        }
      }
      final scr = await WindowsScreensaver.currentPath();
      if (scr != null &&
          scr.toLowerCase().contains('trailersaver') &&
          !scr.toLowerCase().startsWith(home.path.toLowerCase()) &&
          !scr.toLowerCase().startsWith(_short(home.path))) {
        await WindowsScreensaver.install(idleMinutes: settings.screensaverMinutes);
        log('Screensaver now points at ${home.path}');
      }
    } catch (e) {
      log('Home folder setup', error: e);
    }
  }

  static String _short(String p) => WindowsScreensaver.shortPath(p).toLowerCase();

  /// Start menu and desktop shortcuts to the home copy.
  static Future<void> _shortcuts(String exe) async {
    const script = r'''
param([string]$Exe)
$shell = New-Object -ComObject WScript.Shell
$places = @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop'))
foreach ($p in $places) {
  $s = $shell.CreateShortcut((Join-Path $p 'TrailerSaver.lnk'))
  $s.TargetPath = $Exe
  $s.WorkingDirectory = Split-Path $Exe
  $s.Save()
}
''';
    final f = File('${Directory.systemTemp.path}\\trailersaver-shortcuts.ps1');
    await f.writeAsString(script);
    await Process.run('powershell.exe', [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', //
      '-File', f.path, '-Exe', exe,
    ]);
  }
}
