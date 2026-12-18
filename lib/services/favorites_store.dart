import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/game.dart';

/// A game on one of the user's lists (favorites, hidden, don't download).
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

/// A list of games saved on this PC, newest first.
class GameListStore extends ChangeNotifier {
  final String _prefsKey;
  final List<Favorite> _items = [];

  GameListStore(this._prefsKey);

  /// Games hidden by the user: their trailers never play.
  GameListStore.hidden() : this('hidden.v1');

  /// Games whose trailer the user deleted: it isn't downloaded again (it
  /// still streams when online).
  GameListStore.noDownload() : this('offline.noDownload.v1');

  List<Favorite> get items => List.unmodifiable(_items);
  bool contains(String gameKey) => _items.any((f) => f.key == gameKey);
  Set<String> get keys => {for (final f in _items) f.key};
  bool get isEmpty => _items.isEmpty;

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

  /// Adds or removes [game]; returns true if it is now on the list.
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

  /// Adds games by key, title and platform (those already on it stay).
  Future<void> addAll(Iterable<({String key, String title, String system})> games) async {
    await _reload();
    final now = DateTime.now();
    for (final g in games) {
      if (contains(g.key)) continue;
      _items.insert(0, Favorite(key: g.key, title: g.title, system: g.system, addedAt: now));
    }
    await _save();
  }

  Future<void> remove(String gameKey) => removeAll([gameKey]);

  Future<void> removeAll(Iterable<String> gameKeys) async {
    await _reload();
    final gone = gameKeys.toSet();
    _items.removeWhere((f) => gone.contains(f.key));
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

/// Favorites, starred from the player (Ⓨ / F), to look at later.
class FavoritesStore extends GameListStore {
  FavoritesStore() : super('favorites.v1');
}
