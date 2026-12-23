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

  /// Waits (briefly) until the lines noted so far are on disk.
  static Future<void> settle({Duration max = const Duration(milliseconds: 400)}) async {
    final end = DateTime.now().add(max);
    while ((_writing || _pending.isNotEmpty) && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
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

  /// A trailer that wouldn't play: logged as usual and also kept in a
  /// separate short list (Settings → Troubleshooting → "Trailers that
  /// didn't play"), so it isn't pushed out by everything else.
  static void problem(String line) {
    note('PROBLEM: $line');
    final f = _file;
    if (f == null) return;
    final now = DateTime.now().toIso8601String().substring(0, 19).replaceFirst('T', ' ');
    _problems.add('$now  ${redact(line)}');
    _flushProblems(File('${f.parent.path}${Platform.pathSeparator}$problemsFileName'));
  }

  static const problemsFileName = 'trailer_problems.log';
  static const _maxProblems = 150;
  static final _problems = <String>[];
  static bool _writingProblems = false;

  static Future<void> _flushProblems(File f) async {
    if (_writingProblems) return;
    _writingProblems = true;
    try {
      while (_problems.isNotEmpty) {
        final batch = [..._problems];
        _problems.clear();
        var lines = f.existsSync() ? await f.readAsLines() : <String>[];
        lines = [...lines, ...batch];
        if (lines.length > _maxProblems) lines = lines.sublist(lines.length - _maxProblems);
        await f.writeAsString('${lines.join('\n')}\n');
      }
    } catch (_) {
    } finally {
      _writingProblems = false;
    }
  }

  /// Trailers that didn't play, newest last.
  static Future<List<String>> problems() async {
    final f = _file;
    if (f == null) return const [];
    try {
      final p = File('${f.parent.path}${Platform.pathSeparator}$problemsFileName');
      if (!p.existsSync()) return const [];
      return (await p.readAsLines()).where((l) => l.trim().isNotEmpty).toList();
    } catch (_) {
      return const [];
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
