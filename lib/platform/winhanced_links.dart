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
    String? command;
    for (final root in [r'HKCU\Software\Classes', 'HKCR']) {
      try {
        final r = await Process.run('reg', [
          'query',
          '$root\\winhanced\\shell\\open\\command',
          '/ve',
        ]);
        final m = RegExp(r'REG_\w+\s+(.+)').firstMatch('${r.stdout}');
        if (m != null) {
          command = m.group(1)!.trim();
          break;
        }
      } catch (_) {}
    }
    out.writeln('Link handler: ${command ?? 'not found'}');
    final exe = command == null
        ? null
        : RegExp(r'^"([^"]+)"|^(\S+)').firstMatch(command)?.let((m) => m.group(1) ?? m.group(2));
    final dir = exe == null ? null : File(exe).parent;
    if (dir == null || !dir.existsSync()) {
      out.writeln('Winhanced program folder not found.');
      return out.toString();
    }
    out.writeln('Folder: ${dir.path}');
    // Reading big program files takes a moment: off the UI thread.
    final (found, scanned, problem) = await Isolate.run(() => _scan(dir.path));
    if (problem != null) out.writeln('Stopped early: $problem');
    out.writeln('Looked in $scanned program files.');
    out.writeln(found.isEmpty ? 'No winhanced:// links found.' : 'Links found:');
    for (final l in found.toList()..sort()) {
      out.writeln('  $l');
    }
    return out.toString();
  }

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

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
