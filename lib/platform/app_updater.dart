import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/log.dart';
import '../core/result.dart';
import '../services/downloader.dart';
import '../services/updates.dart';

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
    final work = Directory('${Directory.systemTemp.path}\\TrailerSaver-update');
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

  /// Runs after TrailerSaver exits. Logs to update.log next to the zip.
  static const _script = r'''
param([int]$ProcessId, [string]$Zip, [string]$Target, [string]$Exe)
$ErrorActionPreference = 'Stop'
$work = Split-Path $Zip
$log = Join-Path $work 'update.log'
try {
  # Wait for TrailerSaver to close (at most a minute).
  try { Wait-Process -Id $ProcessId -Timeout 60 -ErrorAction SilentlyContinue } catch {}
  Start-Sleep -Milliseconds 500
  $new = Join-Path $work 'new'
  if (Test-Path $new) { Remove-Item $new -Recurse -Force }
  Expand-Archive -Path $Zip -DestinationPath $new -Force
  # Files can stay locked for a moment after the app exits; retry.
  for ($i = 1; $i -le 10; $i++) {
    try {
      Copy-Item -Path (Join-Path $new '*') -Destination $Target -Recurse -Force
      break
    } catch {
      if ($i -eq 10) { throw }
      Start-Sleep -Seconds 1
    }
  }
  "Updated $(Get-Date)" | Out-File $log
} catch {
  "Update failed $(Get-Date): $_" | Out-File $log
}
Start-Process -FilePath $Exe
''';
}
