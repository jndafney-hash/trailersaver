import 'package:shared_preferences/shared_preferences.dart';

/// Games whose trailers played recently, kept between runs (newest last),
/// so each screensaver start doesn't open with the same few games.
class RecentStore {
  static const _key = 'player.recent';
  static const max = 300;

  final List<String> _keys;

  /// Starts empty; [load] fills it in the background, so starting the
  /// trailers never waits for it.
  RecentStore() : _keys = [];

  /// For tests.
  RecentStore.inMemory([List<String>? keys]) : _keys = [...?keys];

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getStringList(_key) ?? const [];
      // Keep anything played meanwhile as the newest.
      final played = [..._keys];
      _keys
        ..clear()
        ..addAll(saved.where((k) => !played.contains(k)))
        ..addAll(played);
    } catch (_) {}
  }

  /// The last [count] games played, newest first.
  Set<String> last(int count) => _keys.reversed.take(count < 0 ? 0 : count).toSet();

  void played(String key) {
    _keys
      ..remove(key)
      ..add(key);
    if (_keys.length > max) _keys.removeRange(0, _keys.length - max);
    _save();
  }

  bool _saving = false;
  Future<void> _save() async {
    if (_saving) return;
    _saving = true;
    try {
      await Future<void>.delayed(const Duration(seconds: 2));
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_key, _keys);
    } catch (_) {
    } finally {
      _saving = false;
    }
  }
}
