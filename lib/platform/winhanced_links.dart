import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// Finds out which `winhanced://` links Winhanced understands, since it
/// doesn't document them: reads its link handler from the registry and
/// looks for `winhanced://…` text inside its own program files (.exe/.dll
/// only, read-only; never its data, settings or sign-in files).
abstract final class WinhancedLinks {
  static bool get isSupported => Platform.isWindows;

  /// A plain-text report for Settings → Troubleshooting.
  static Future<String> report() async {
    if (!isSupported) return 'Only on Windows.';
    final out = StringBuffer();
    final folders = <String>{};
    void addExe(String? path) {
      final p = path?.trim().replaceAll('"', '');
      if (p == null || p.isEmpty) return;
      final f = File(p);
      folders.add(f.existsSync() ? f.parent.path : p);
    }

    // How Windows opens winhanced:// links (as an app or a packaged app).
    for (final root in [r'HKCU\Software\Classes', 'HKCR']) {
      final text = await _run('reg', ['query', '$root\\winhanced', '/s']);
      if (text.trim().isEmpty || text.contains('ERROR')) continue;
      out.writeln('Registry $root\\winhanced:');
      for (final l in text.split('\n').where((l) => l.trim().isNotEmpty).take(12)) {
        out.writeln('  ${l.trim()}');
      }
      for (final m in RegExp(r'"([^"]+\.exe)"|(\S+\.exe)', caseSensitive: false).allMatches(text)) {
        addExe(m.group(1) ?? m.group(2));
      }
    }
    // A packaged (Store-style) install, and the running program.
    addExe(
      await _ps(r"(Get-AppxPackage *winhanced* | Select-Object -First 1).InstallLocation + '\x'")
          .then((p) => p.trim() == r'\x' ? null : p.trim()),
    );
    for (final p in (await _ps(
      r'(Get-Process winhanced* -ErrorAction SilentlyContinue).Path',
    )).split('\n')) {
      addExe(p);
    }
    final env = Platform.environment;
    for (final base in [
      env['ProgramFiles'],
      env['ProgramFiles(x86)'],
      '${env['LOCALAPPDATA']}\\Programs',
    ]) {
      if (base != null) folders.add('$base\\Winhanced');
    }
    final existing = folders.where((f) => Directory(f).existsSync()).toList();
    out.writeln('Program folders: ${existing.isEmpty ? 'none found' : existing.join(', ')}');
    if (existing.isEmpty) return out.toString();

    // Reading big program files takes a moment: off the UI thread.
    final found = <String>{};
    var scanned = 0;
    for (final dir in existing) {
      final (f, n, problem) = await Isolate.run(() => _scan(dir));
      found.addAll(f);
      scanned += n;
      if (problem != null) out.writeln('Stopped early in $dir: $problem');
    }
    out.writeln('Looked in $scanned program files.');
    out.writeln(found.isEmpty ? 'No winhanced:// links found.' : 'Links found:');
    for (final l in found.toList()..sort()) {
      out.writeln('  $l');
    }
    return out.toString();
  }

  static Future<String> _run(String exe, List<String> args) async {
    try {
      final r = await Process.run(exe, args);
      return '${r.stdout}';
    } catch (_) {
      return '';
    }
  }

  static Future<String> _ps(String command) =>
      _run('powershell', ['-NoProfile', '-NonInteractive', '-Command', command]);

  static (Set<String>, int, String?) _scan(String folder) {
    final found = <String>{};
    var scanned = 0;
    try {
      for (final e in Directory(folder).listSync(recursive: true, followLinks: false)) {
        if (e is! File) continue;
        final name = e.path.toLowerCase();
        if (!name.endsWith('.dll') && !name.endsWith('.exe')) continue;
        if (e.lengthSync() > 300 * 1024 * 1024) continue;
        scanned++;
        found.addAll(linksIn(e.readAsBytesSync()));
        if (found.length > 200) break;
      }
    } catch (e) {
      return (found, scanned, '$e');
    }
    return (found, scanned, null);
  }

  /// `winhanced://…` strings in [bytes], as plain text or UTF-16 (.NET).
  static Set<String> linksIn(List<int> bytes) {
    final found = <String>{};
    final pattern = RegExp(r'winhanced://[\w\-./?=&%{}:]*', caseSensitive: false);
    // Plain 8-bit text.
    found.addAll(pattern.allMatches(latin1.decode(bytes, allowInvalid: true)).map((m) => m[0]!));
    // UTF-16LE (.NET string literals): take every other byte.
    for (final offset in [0, 1]) {
      final narrow = <int>[];
      for (var i = offset; i + 1 < bytes.length; i += 2) {
        narrow.add(bytes[i + 1] == 0 ? bytes[i] : 0);
      }
      found.addAll(pattern.allMatches(latin1.decode(narrow)).map((m) => m[0]!));
    }
    return found;
  }
}
