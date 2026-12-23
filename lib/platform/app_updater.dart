import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/log.dart';
import '../core/result.dart';
import '../services/downloader.dart';
import '../services/updates.dart';
import 'app_home.dart';

/// Windows self-update: download the new zip, then a small PowerShell
/// script waits for TrailerSaver to close, copies the new files over the
/// app folder and starts it again. Settings, favorites and saved trailers
/// live in AppData, not the app folder, so they are kept.
class AppUpdater {
  static bool get isSupported => Platform.isWindows;

  static Directory get installDir => File(Platform.resolvedExecutable).parent;

  /// The normal program (not the `.scr` copy) to start after updating.
  static String get _exe {
    final running = Platform.resolvedExecutable;
    if (running.toLowerCase().endsWith('.exe')) return running;
    return '${installDir.path}\\trailersaver.exe';
  }

  /// Matches [UpdateInstaller]. On Ok the caller should quit the app.
  static Future<Result<void>> install(
    http.Client client,
    UpdateInfo info,
    void Function(double) onProgress,
  ) async {
    if (!isSupported) {
      return const Err(Failure(FailureKind.invalidInput, 'Only available on Windows.'));
    }
    if (!await _canWrite(installDir)) {
      return const Err(
        Failure(
          FailureKind.invalidInput,
          'TrailerSaver is in a protected folder (like Program Files), so it can\'t '
          'update itself. Move the TrailerSaver folder somewhere like Documents, or '
          'download the new zip from GitHub.',
        ),
      );
    }
    final problem = locationProblem();
    if (problem != null) return Err(Failure(FailureKind.invalidInput, problem));
    final work = _work;
    try {
      if (await work.exists()) await work.delete(recursive: true);
      await work.create(recursive: true);
      final zip = File('${work.path}\\update.zip');
      await downloadTo(
        client,
        info.zipUrl,
        zip,
        idleTimeout: const Duration(seconds: 60),
        onProgress: (got, total) {
          final size = total ?? info.zipBytes;
          if (size != null && size > 0) onProgress((got / size).clamp(0, 1));
        },
      );
      if (!await _looksLikeZip(zip)) {
        return const Err(Failure(FailureKind.badResponse, 'The download was damaged. Try again.'));
      }
      // The build publishes the zip's fingerprint: install only an exact match.
      final expected = info.zipSha256;
      if (expected != null) {
        final actual = await _sha256(zip);
        if (actual != expected) {
          log('Update zip fingerprint mismatch (expected $expected, got $actual)');
          await zip.delete().catchError((_) => zip);
          return const Err(
            Failure(
              FailureKind.badResponse,
              'The download didn\'t match the published build, so it wasn\'t installed. '
              'Try again later.',
            ),
          );
        }
      }
      // Preferred: unpack with Windows' own tar and let the new version
      // copy itself into place once this one has quit (see AppHome). No
      // PowerShell needed, which some PCs block.
      if (AppHome.runningFromHome) {
        final staged = await _unpack(zip, Directory('${work.path}\\new'));
        if (staged != null) {
          await Process.start(
            '${staged.path}\\trailersaver.exe',
            const [],
            mode: ProcessStartMode.detached,
            environment: {AppHome.finishUpdateVar: '$pid', AppHome.handedOverVar: ''},
          );
          log('Update ${info.build} unpacked; new version will finish installing');
          return const Ok(null);
        }
      }
      final script = File('${work.path}\\update.ps1');
      await script.writeAsString(_script);
      await Process.start('powershell.exe', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        script.path,
        '-ProcessId',
        '$pid',
        '-Zip',
        zip.path,
        '-Target',
        installDir.path,
        '-Exe',
        _exe,
      ], mode: ProcessStartMode.detached);
      log('Update ${info.build} downloaded; installer started');
      return const Ok(null);
    } on DownloadException catch (e) {
      return Err(Failure(FailureKind.network, 'Download failed: ${e.message}'));
    } catch (e) {
      log('Update failed', error: e);
      return Err(Failure(FailureKind.invalidInput, 'Update failed: $e'));
    }
  }

  /// SHA-256 of [file] as lowercase hex, using Windows' built-in certutil;
  /// null if it couldn't be worked out.
  static Future<String?> _sha256(File file) async {
    try {
      final r = await Process.run('certutil', ['-hashfile', file.path, 'SHA256']);
      if (r.exitCode != 0) return null;
      final hex = RegExp(
        r'^[0-9a-fA-F ]{64,}$',
        multiLine: true,
      ).firstMatch('${r.stdout}'.replaceAll('\r', ''));
      return hex?[0]!.replaceAll(' ', '').toLowerCase();
    } catch (e) {
      log('Could not check the update', error: e);
      return null;
    }
  }

  /// Unzips [zip] into [dest] with tar.exe (built into Windows 10 and 11).
  /// Returns the folder holding trailersaver.exe, or null if that failed.
  static Future<Directory?> _unpack(File zip, Directory dest) async {
    try {
      if (await dest.exists()) await dest.delete(recursive: true);
      await dest.create(recursive: true);
      final r = await Process.run('tar', ['-xf', zip.path, '-C', dest.path]);
      if (r.exitCode != 0) {
        log('tar failed: ${r.stderr}');
        return null;
      }
      if (File('${dest.path}\\trailersaver.exe').existsSync()) return dest;
      for (final d in dest.listSync().whereType<Directory>()) {
        if (File('${d.path}\\trailersaver.exe').existsSync()) return d;
      }
    } catch (e) {
      log('Unpacking the update failed', error: e);
    }
    return null;
  }

  /// Notes the outcome where [lastResult] finds it on the next start.
  static void writeResult(String line) {
    try {
      File('${_work.path}\\update.log')
          .writeAsStringSync('${DateTime.now().toIso8601String()} $line\n', mode: FileMode.append);
    } catch (_) {}
  }

  static Future<bool> _canWrite(Directory dir) async {
    final probe = File('${dir.path}\\.update-check');
    try {
      await probe.writeAsString('ok');
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _looksLikeZip(File f) async {
    if (await f.length() < 1024 * 1024) return false;
    final head = await f.openRead(0, 2).first;
    return head.length == 2 && head[0] == 0x50 && head[1] == 0x4B; // "PK"
  }

  /// Folder the update works in (download, script, log).
  static Directory get _work => Directory('${Directory.systemTemp.path}\\TrailerSaver-update');

  /// Why updating can't work from where TrailerSaver is running, or null.
  static String? locationProblem() {
    if (!isSupported) return null;
    final dir = installDir.path.toLowerCase();
    final temp = Directory.systemTemp.path.toLowerCase();
    if (dir.startsWith(temp) || dir.contains(r'\temp\')) {
      return 'TrailerSaver is running from a temporary folder, probably straight from '
          'inside the zip. Updates would be lost each time. Right-click the zip, choose '
          '"Extract All", and open trailersaver.exe from the extracted folder.';
    }
    if (dir.contains(r'\program files')) {
      return 'TrailerSaver is in Program Files, which Windows protects, so it can\'t '
          'update itself. Move the TrailerSaver folder to e.g. Documents.';
    }
    return null;
  }

  /// What the last update did, read once from its log (then forgotten).
  /// (true, message) = updated; (false, message) = failed; null = none.
  static (bool, String)? lastResult() {
    if (!isSupported) return null;
    final logFile = File('${_work.path}\\update.log');
    try {
      if (!logFile.existsSync()) return null;
      final lines = logFile.readAsLinesSync().where((l) => l.trim().isNotEmpty).toList();
      logFile.renameSync('${logFile.path}.seen');
      final last = lines.lastWhere(
        (l) => l.contains('UPDATED') || l.contains('FAILED'),
        orElse: () => '',
      );
      if (last.contains('UPDATED')) return (true, 'Update installed.');
      if (last.contains('FAILED')) {
        return (false, 'The last update didn\'t install: ${last.split('FAILED:').last.trim()}');
      }
    } catch (e) {
      log('Could not read update log', error: e);
    }
    return null;
  }

  /// The last lines of the start and update logs in
  /// %TEMP%\\TrailerSaver-update, plus where this copy runs from.
  static String recentLog() {
    final out = StringBuffer()
      ..writeln('Running from: ${installDir.path}')
      ..writeln(
        'Home folder: ${AppHome.dir?.path ?? '?'}'
        '${AppHome.runningFromHome ? ' (this is it)' : ' (NOT running from it)'}',
      );
    for (final name in ['start.log', 'update.log', 'update.log.seen']) {
      final f = File('${_work.path}\\$name');
      try {
        if (!f.existsSync()) continue;
        final lines = f.readAsLinesSync().where((l) => l.trim().isNotEmpty).toList();
        out
          ..writeln()
          ..writeln('$name:');
        for (final l in lines.skip(lines.length > 15 ? lines.length - 15 : 0)) {
          out.writeln(l);
        }
      } catch (_) {}
    }
    return out.toString().trim();
  }

  /// Opens the TrailerSaver folder in File Explorer.
  static Future<void> openFolder() async {
    if (isSupported) await Process.start('explorer.exe', [installDir.path]);
  }

  /// Runs after TrailerSaver exits: makes sure every TrailerSaver from this
  /// folder has closed, unpacks the zip, copies it over file by file,
  /// checks the program really changed, then starts TrailerSaver again.
  /// Writes update.log next to the zip; the app reads it on the next start.
  static const _script = r'''
param([int]$ProcessId, [string]$Zip, [string]$Source, [string]$Target, [string]$Exe, [string]$ExeArgs, [int]$Build)
$ErrorActionPreference = 'Stop'
$work = Split-Path $MyInvocation.MyCommand.Path
$log = Join-Path $work 'update.log'
function Log($m) { "$(Get-Date -Format s) $m" | Out-File -FilePath $log -Append -Encoding utf8 }
try {
  Log "Updating $Target"
  $p = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
  if ($p -and -not $p.WaitForExit(20000)) {
    Log 'TrailerSaver still running; closing it'
    Stop-Process -Id $ProcessId -Force -ErrorAction SilentlyContinue
  }
  # Extra-monitor players and the screensaver copy use the same files.
  $prefix = $Target.TrimEnd('\') + '\'
  Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) } |
    Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 1

  if ($Source) {
    $root = $Source  # moving an unpacked copy into TrailerSaver's home folder
  } else {
    $new = Join-Path $work 'new'
    if (Test-Path $new) { Remove-Item $new -Recurse -Force }
    Expand-Archive -LiteralPath $Zip -DestinationPath $new -Force
    $root = $new
  }
  if (-not (Test-Path (Join-Path $root 'trailersaver.exe'))) {
    $sub = Get-ChildItem -LiteralPath $root -Directory |
      Where-Object { Test-Path (Join-Path $_.FullName 'trailersaver.exe') } | Select-Object -First 1
    if (-not $sub) { throw 'trailersaver.exe is missing from the download' }
    $root = $sub.FullName
  }

  # File by file, so folders are merged, never nested.
  $files = Get-ChildItem -LiteralPath $root -Recurse -File
  foreach ($f in $files) {
    $rel = $f.FullName.Substring($root.TrimEnd('\').Length).TrimStart('\')
    if ($rel -like 'build.txt') { continue }
    $dest = Join-Path $Target $rel
    $dir = Split-Path $dest
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    for ($i = 1; $i -le 10; $i++) {
      try { Copy-Item -LiteralPath $f.FullName -Destination $dest -Force; break }
      catch {
        if ($i -eq 10) { throw "could not replace $rel ($($_.Exception.Message))" }
        Start-Sleep -Seconds 1
      }
    }
  }

  # The game code is data\app.so; check it and the exe really changed.
  foreach ($check in @('trailersaver.exe', 'data\app.so')) {
    $a = Join-Path $root $check
    $b = Join-Path $Target $check
    if ((Test-Path $a) -and ((Get-FileHash -LiteralPath $a).Hash -ne (Get-FileHash -LiteralPath $b).Hash)) {
      throw "$check was not replaced"
    }
  }
  if ($Build -gt 0) { Set-Content -LiteralPath (Join-Path $Target 'build.txt') -Value $Build }
  Log "UPDATED $($files.Count) files"
} catch {
  Log "FAILED: $($_.Exception.Message)"
}
if ($ExeArgs) { Start-Process -FilePath $Exe -ArgumentList $ExeArgs } else { Start-Process -FilePath $Exe }
''';
}
