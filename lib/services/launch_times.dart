import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// How long each game took to show its window after Ⓐ, kept between runs,
/// so the launch screen's bar can fill at about the right pace.
class LaunchTimes {
  static const _key = 'launch.seconds';
  static const max = 200;

  /// Game key → seconds, oldest first.
  final Map<String, int> _seconds;

  /// Starts empty; [load] fills it in the background.
  LaunchTimes() : _seconds = {};

  /// For tests.
  LaunchTimes.inMemory([Map<String, int>? seconds]) : _seconds = {...?seconds};

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = jsonDecode(p.getString(_key) ?? '{}');
      if (saved is! Map) return;
      final noted = {..._seconds};
      _seconds
        ..clear()
        ..addAll({
          for (final e in saved.entries)
            if (e.value is num) '${e.key}': (e.value as num).round(),
        })
        ..addAll(noted);
    } catch (_) {}
  }

  /// The expected wait for [gameKey]: its last time, else the typical time
  /// of other games, else [fallback].
  Duration expected(String gameKey, {Duration fallback = const Duration(seconds: 20)}) {
    final own = _seconds[gameKey];
    if (own != null) return Duration(seconds: own);
    if (_seconds.length < 3) return fallback;
    final sorted = _seconds.values.toList()..sort();
    return Duration(seconds: sorted[sorted.length ~/ 2]);
  }

  /// True if [gameKey] has launched before (so [expected] is its own time).
  bool knows(String gameKey) => _seconds.containsKey(gameKey);

  void note(String gameKey, Duration took) {
    _seconds
      ..remove(gameKey)
      ..[gameKey] = took.inSeconds.clamp(1, 600);
    while (_seconds.length > max) {
      _seconds.remove(_seconds.keys.first);
    }
    _save();
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, jsonEncode(_seconds));
    } catch (_) {}
  }

  /// How full the bar is after [elapsed] of an [expected] wait: steady up
  /// to 90 % at the expected time, then creeping towards (never reaching)
  /// the end, so it never sits full while still waiting.
  static double progress(Duration elapsed, Duration expected) {
    final e = expected.inMilliseconds <= 0 ? 1 : expected.inMilliseconds;
    final t = elapsed.inMilliseconds / e;
    if (t <= 1) return 0.9 * t;
    return 0.9 + 0.09 * (1 - 1 / (1 + (t - 1) * 2));
  }
}
