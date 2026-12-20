import 'package:shared_preferences/shared_preferences.dart';

/// Games whose trailers played recently, kept between runs (newest last),
/// so each screensaver start doesn't open with the same few games.
class RecentStore {
  static const _key = 'player.recent';
  static const max = 300;

  final List<String> _keys;
  RecentStore._(this._keys);

  static Future<RecentStore> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return RecentStore._([...?p.getStringList(_key)]);
    } catch (_) {
      return RecentStore._([]);
    }
  }

  /// For tests.
  RecentStore.inMemory([List<String>? keys]) : _keys = [...?keys];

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
