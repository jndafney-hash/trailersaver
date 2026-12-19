import 'dart:io';

import '../core/log.dart';

/// A short text log on the device (what played, what failed and why), so
/// problems on the user's PC or handheld can be seen without a debugger.
/// Shown under Settings → Troubleshooting. Never contains API keys.
abstract final class AppLog {
  static File? _file;
  static final _pending = <String>[];
  static bool _writing = false;

  static const fileName = 'trailersaver.log';
  static const _maxLines = 400;

  static void init(Directory supportDir) {
    _file = File('${supportDir.path}${Platform.pathSeparator}$fileName');
  }

  /// Adds a line (also to the debug log). Never throws, never blocks.
  static void note(String line) {
    log(line);
    final now = DateTime.now().toIso8601String().substring(0, 19).replaceFirst('T', ' ');
    _pending.add('$now  ${redact(line)}');
    _flush();
  }

  static Future<void> _flush() async {
    final f = _file;
    if (f == null || _writing) return;
    _writing = true;
    try {
      while (_pending.isNotEmpty) {
        final batch = [..._pending];
        _pending.clear();
        var lines = f.existsSync() ? await f.readAsLines() : <String>[];
        lines = [...lines, ...batch];
        if (lines.length > _maxLines) lines = lines.sublist(lines.length - _maxLines ~/ 2);
        await f.writeAsString('${lines.join('\n')}\n');
      }
    } catch (_) {
      // Logging must never break the app.
    } finally {
      _writing = false;
    }
  }

  /// The last [count] lines, oldest first.
  static Future<List<String>> tail([int count = 80]) async {
    final f = _file;
    if (f == null) return const [];
    try {
      if (!f.existsSync()) return const [];
      final lines = (await f.readAsLines()).where((l) => l.trim().isNotEmpty).toList();
      return lines.length > count ? lines.sublist(lines.length - count) : lines;
    } catch (_) {
      return const [];
    }
  }
}
