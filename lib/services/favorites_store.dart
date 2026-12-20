import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/game.dart';

/// A game the user starred from the player (Ⓨ / F), to look at later.
class Favorite {
  final String key; // Game.key
  final String title;
  final String system; // Game.systemLabel at the time
  final DateTime addedAt;

  const Favorite({
    required this.key,
    required this.title,
    required this.system,
    required this.addedAt,
  });

  factory Favorite.of(Game g, DateTime now) =>
      Favorite(key: g.key, title: g.title, system: g.systemLabel, addedAt: now);

  Map<String, Object> toJson() => {
    'key': key,
    'title': title,
    'system': system,
    'addedAt': addedAt.toIso8601String(),
  };

  static Favorite? fromJson(Object? j) {
    if (j is! Map || j['key'] is! String) return null;
    return Favorite(
      key: j['key'] as String,
      title: (j['title'] as String?) ?? '',
      system: (j['system'] as String?) ?? '',
      addedAt: DateTime.tryParse('${j['addedAt']}') ?? DateTime(2026),
    );
  }
}

/// Favorites, saved on this PC. Newest first. The same kind of list (with
/// [FavoritesStore.hiddenKey]) keeps the games marked "Don't play".
class FavoritesStore extends ChangeNotifier {
  static const hiddenKey = 'hidden.v1';
  final String _prefsKey;

  // ignore: prefer_initializing_formals
  FavoritesStore({String prefsKey = 'favorites.v1'}) : _prefsKey = prefsKey;
  final List<Favorite> _items = [];

  List<Favorite> get items => List.unmodifiable(_items);
  bool contains(String gameKey) => _items.any((f) => f.key == gameKey);
  Set<String> get keys => {for (final f in _items) f.key};

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_prefsKey);
    _items.clear();
    if (raw != null) {
      try {
        _items.addAll((jsonDecode(raw) as List).map(Favorite.fromJson).nonNulls);
      } catch (_) {}
    }
    notifyListeners();
  }

  /// Adds or removes [game]; returns true if it is now a favorite.
  Future<bool> toggle(Game game) async {
    await _reload();
    final now = contains(game.key);
    if (now) {
      _items.removeWhere((f) => f.key == game.key);
    } else {
      _items.insert(0, Favorite.of(game, DateTime.now()));
    }
    await _save();
    return !now;
  }

  /// Adds games that aren't in the list yet (from the offline screen,
  /// where only key, title and system are known).
  Future<void> addAll(Iterable<Favorite> items) async {
    await _reload();
    for (final f in items) {
      if (!contains(f.key)) _items.insert(0, f);
    }
    await _save();
  }

  Future<void> removeAll(Iterable<String> gameKeys) async {
    await _reload();
    final drop = gameKeys.toSet();
    _items.removeWhere((f) => drop.contains(f.key));
    await _save();
  }

  Future<void> remove(String gameKey) async {
    await _reload();
    _items.removeWhere((f) => f.key == gameKey);
    await _save();
  }

  /// Another TrailerSaver window (extra monitor) may have changed them.
  Future<void> _reload() async {
    try {
      await (await SharedPreferences.getInstance()).reload();
      final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
      if (raw == null) return;
      final fresh = (jsonDecode(raw) as List).map(Favorite.fromJson).nonNulls.toList();
      _items
        ..clear()
        ..addAll(fresh);
    } catch (_) {}
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_prefsKey, jsonEncode([for (final f in _items) f.toJson()]));
    notifyListeners();
  }
}
