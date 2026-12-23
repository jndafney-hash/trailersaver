import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models/game.dart';
import 'catalog.dart';
import 'favorites_store.dart';
import 'offline_store.dart';
import 'settings_store.dart';

enum OfflineMode {
  off('Off'),
  favorites('Favorites'),
  all('All games');

  final String label;
  const OfflineMode(this.label);

  static OfflineMode byName(String? name) => values.where((m) => m.name == name).firstOrNull ?? off;
}

enum OfflineItemState {
  saved,
  downloading,
  queued,
  failed,

  /// Deleted by the user: won't download again until allowed.
  deleted,

  /// Offline mode doesn't want it (not a favorite, or marked "Don't play").
  notSaving,
}

/// One game's line on the offline trailers screen.
class OfflineItem {
  final String key;
  final String title;
  final String system;
  final OfflineItemState state;

  /// Why it couldn't be saved ([OfflineItemState.failed]).
  final String? reason;

  /// Marked "Don't play".
  final bool hidden;

  const OfflineItem(
    this.key,
    this.title,
    this.system,
    this.state, {
    this.reason,
    this.hidden = false,
  });
}

/// Saves trailers for offline in the background, one at a time.
///
/// Games come from catalogs it [watch]es: the player's (so trailers save
/// while TrailerSaver plays) and the one "Download now" starts. Favorites
/// go to the front of the line. When the storage limit is reached it stops
/// saving new trailers; it never deletes saved ones to make room.
class OfflineSync extends ChangeNotifier {
  final OfflineStore store;
  final FavoritesStore favorites;

  /// Games marked "Don't play": never downloaded.
  final FavoritesStore hidden;

  OfflineSync(this.store, this.favorites, this.hidden) {
    favorites.addListener(_onFavoritesChanged);
  }

  OfflineMode mode = OfflineMode.off;
  bool hd = true;

  /// Storage limit in bytes, null = no limit.
  int? maxBytes;

  final _queue = <PlayableEntry>[];

  /// Deleted while downloading: give up on these.
  final _cancelKeys = <String>{};
  final _queued = <String>{};

  /// Couldn't be saved this session (no saveable video, download failed),
  /// with the reason shown on the offline trailers screen.
  final _skipped = <String, String>{};

  /// Every game with trailers seen so far, so a newly starred favorite can
  /// be saved right away.
  final _seen = <String, PlayableEntry>{};
  final _subs = <StreamSubscription<PlayableEntry>>[];

  /// The catalog "Download now" started, while it is still in use.
  Catalog? scanning;

  /// Title being saved right now.
  String? current;
  String? currentKey;
  int savedCount = 0;
  int failedCount = 0;

  /// Progress for the settings screen, over the games found so far that
  /// offline mode wants: how many have a saved trailer, how many couldn't
  /// be saved, and how many there are in all.
  ({int saved, int failed, int total}) get progress {
    var saved = 0, failed = 0, total = 0;
    for (final e in _seen.values) {
      if (!wants(e.game)) continue;
      total++;
      if (store.has(e.game.key)) {
        saved++;
      } else if (_skipped.containsKey(e.game.key)) {
        failed++;
      }
    }
    return (saved: saved, failed: failed, total: total);
  }

  /// Every game found so far plus every saved trailer (even from earlier
  /// runs), for the offline trailers screen.
  List<OfflineItem> get items {
    final out = <String, OfflineItem>{};
    for (final t in store.items) {
      out[t.key] = OfflineItem(
        t.key,
        t.title,
        t.system,
        OfflineItemState.saved,
        hidden: hidden.contains(t.key),
      );
    }
    for (final e in _seen.values) {
      final key = e.game.key;
      if (out.containsKey(key)) continue;
      final reason = _skipped[key];
      final state = store.isDeleted(key)
          ? OfflineItemState.deleted
          : hidden.contains(key)
          ? OfflineItemState.notSaving
          : !wants(e.game)
          ? OfflineItemState.notSaving
          : key == currentKey
          ? OfflineItemState.downloading
          : reason != null
          ? OfflineItemState.failed
          : OfflineItemState.queued;
      out[key] = OfflineItem(
        key,
        e.game.title,
        e.game.systemLabel,
        state,
        reason: reason,
        hidden: hidden.contains(key),
      );
    }
    // Hidden games aren't in the player's catalog any more: list them from
    // the hidden list so they can still be found and played again.
    for (final f in hidden.items) {
      out.putIfAbsent(
        f.key,
        () => OfflineItem(f.key, f.title, f.system, OfflineItemState.notSaving, hidden: true),
      );
    }
    return out.values.toList();
  }

  /// Deletes these games' trailers (and keeps them from downloading again).
  Future<void> deleteGames(Set<String> keys) async {
    _cancelKeys.addAll(keys); // abandons it if it is downloading now
    _queue.removeWhere((e) => keys.contains(e.game.key));
    _queued.removeAll(keys);
    await store.deleteGames(keys);
    notifyListeners();
  }

  /// Lets deleted games download again, and queues them.
  Future<void> allowAgain(Set<String> keys) async {
    // Forget they were deleted mid-download, or the new download would
    // cancel itself straight away.
    _cancelKeys.removeAll(keys);
    await store.allowAgain(keys);
    for (final k in keys) {
      _skipped.remove(k);
      final e = _seen[k];
      if (e != null) offer(e);
    }
    notifyListeners();
  }

  /// Tries again to save games whose download failed. Returns how many
  /// were lined up again.
  int retry(Iterable<String> keys) {
    var n = 0;
    for (final key in keys.toList()) {
      if (_skipped.remove(key) == null) continue;
      if (failedCount > 0) failedCount--;
      final entry = _seen[key];
      if (entry != null) {
        full = false;
        offer(entry);
        n++;
      }
    }
    notifyListeners();
    return n;
  }

  /// Every failed game, tried again.
  int retryFailed() => retry(_skipped.keys.toList());

  /// Marks games "Don't play" (or plays them again). Hidden games aren't
  /// downloaded; their saved trailers stay until deleted.
  Future<void> setHidden(Iterable<OfflineItem> games, bool hide) async {
    if (hide) {
      await hidden.addAll([
        for (final g in games)
          Favorite(key: g.key, title: g.title, system: g.system, addedAt: DateTime.now()),
      ]);
      final keys = {for (final g in games) g.key};
      _queue.removeWhere((e) => keys.contains(e.game.key));
      _queued.removeAll(keys);
    } else {
      await hidden.removeAll(games.map((g) => g.key));
      for (final g in games) {
        final e = _seen[g.key];
        if (e != null) offer(e);
      }
    }
    notifyListeners();
  }

  /// The storage limit was reached.
  bool full = false;

  /// Battery saver: hold downloads while this says so (checked before each).
  bool Function()? paused;
  Timer? _retry;

  bool _running = false;
  bool _stopped = false;
  Completer<void>? _idle;

  bool get busy =>
      _running ||
      (scanning != null &&
          scanning!.status != CatalogStatus.done &&
          scanning!.status != CatalogStatus.failed);

  void configure(Settings s) {
    final newMode = OfflineMode.byName(s.offlineMode);
    final newMax = s.offlineLimitGb <= 0 ? null : s.offlineLimitGb * 1000 * 1000 * 1000;
    if (newMax != maxBytes || newMode != mode) full = false;
    mode = newMode;
    hd = s.offlineHd;
    maxBytes = newMax;
    if (mode == OfflineMode.off) stop();
    notifyListeners();
  }

  bool wants(Game game) =>
      !hidden.contains(game.key) &&
      !store.isDeleted(game.key) &&
      switch (mode) {
        OfflineMode.off => false,
        OfflineMode.favorites => favorites.contains(game.key),
        OfflineMode.all => true,
      };

  /// Saves [entry]'s trailer later if offline mode wants it.
  void offer(PlayableEntry entry) {
    final key = entry.game.key;
    _seen[key] = entry;
    if (full ||
        !wants(entry.game) ||
        store.has(key) ||
        _queued.contains(key) ||
        _skipped.containsKey(key)) {
      return;
    }
    _queued.add(key);
    if (favorites.contains(key)) {
      _queue.insert(0, entry);
    } else {
      _queue.add(entry);
    }
    _pump();
  }

  /// Offers every game [catalog] finds, now and as it finds more.
  /// With offline mode off nothing is saved, but the games still show on
  /// the trailers screen (to search, hide, ...).
  void watch(Catalog catalog) {
    catalog.entries.toList().forEach(offer);
    // Catalogs close their stream when disposed; forget them then.
    late final StreamSubscription<PlayableEntry> sub;
    sub = catalog.added.listen(offer, onDone: () => _subs.remove(sub));
    _subs.add(sub);
  }

  /// Looks through the library with [catalog] (built for the current
  /// mode) and saves everything it finds.
  void downloadNow(Catalog catalog) {
    scanning?.dispose();
    scanning = catalog..addListener(notifyListeners);
    full = false;
    _skipped.clear();
    savedCount = 0;
    failedCount = 0;
    _stopped = false;
    watch(catalog);
    catalog.load();
    notifyListeners();
  }

  void _onFavoritesChanged() {
    if (mode != OfflineMode.favorites) return;
    for (final key in favorites.keys) {
      final entry = _seen[key];
      if (entry != null) offer(entry);
    }
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    _stopped = false;
    _idle = Completer<void>();
    notifyListeners();
    try {
      while (_queue.isNotEmpty && !_stopped && !full) {
        if (paused?.call() ?? false) {
          // Try again later (e.g. once plugged in).
          _retry?.cancel();
          _retry = Timer(const Duration(minutes: 5), _pump);
          break;
        }
        final entry = _queue.removeAt(0);
        _queued.remove(entry.game.key);
        if (!wants(entry.game) || store.has(entry.game.key)) continue;
        current = entry.game.title;
        currentKey = entry.game.key;
        notifyListeners();
        switch (await _saveOne(entry)) {
          case SaveOutcome.saved:
            if (store.isDeleted(entry.game.key)) {
              // Deleted while it finished downloading.
              await store.removeWhere((t) => t.key == entry.game.key);
            } else {
              savedCount++;
            }
          case SaveOutcome.full:
            full = true;
          case SaveOutcome.unsupported:
            _skipped[entry.game.key] = 'No trailer in a format that can be saved';
            failedCount++;
          case SaveOutcome.failed:
            _skipped[entry.game.key] = 'Download failed. It will be tried again next time.';
            failedCount++;
          case SaveOutcome.cancelled:
            break;
        }
      }
    } finally {
      current = null;
      currentKey = null;
      _running = false;
      _idle?.complete();
      _idle = null;
      notifyListeners();
    }
  }

  /// Tries the game's trailers in order (main trailer first) until one
  /// can be saved.
  Future<SaveOutcome> _saveOne(PlayableEntry entry) async {
    var outcome = SaveOutcome.unsupported;
    for (final trailer in entry.trailers) {
      outcome = await store.save(
        entry.game,
        trailer,
        hd: hd,
        maxTotalBytes: maxBytes,
        cancelled: () => _stopped || _cancelKeys.contains(entry.game.key),
      );
      if (outcome != SaveOutcome.unsupported) return outcome;
    }
    return outcome;
  }

  /// Stops saving (the current download is abandoned).
  void stop() {
    _stopped = true;
    _retry?.cancel();
    _queue.clear();
    _queued.clear();
    scanning?.removeListener(notifyListeners);
    scanning?.dispose();
    scanning = null;
    notifyListeners();
  }

  /// Favorites-only mode: drop saved trailers of games no longer starred.
  Future<int> pruneUnwanted() async {
    if (mode != OfflineMode.favorites) return 0;
    final n = await store.removeWhere((t) => !favorites.contains(t.key));
    if (n > 0) full = false;
    return n;
  }

  /// Deletes everything saved, stopping any download first.
  Future<void> wipe() async {
    stop();
    await _idle?.future;
    await store.wipe();
    full = false;
    _skipped.clear();
    savedCount = 0;
    failedCount = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    favorites.removeListener(_onFavoritesChanged);
    for (final s in _subs) {
      s.cancel();
    }
    stop();
    super.dispose();
  }
}
