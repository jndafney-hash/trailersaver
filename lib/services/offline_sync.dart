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

  /// Not being downloaded: hidden, its trailer was deleted, or offline
  /// mode doesn't want it (see [OfflineItem.reason]).
  skipped,
}

/// One game's line on the trailers screen.
class OfflineItem {
  final String key;
  final String title;
  final String system;
  final OfflineItemState state;

  /// Why it couldn't be saved ([OfflineItemState.failed]) or isn't being
  /// saved ([OfflineItemState.skipped]).
  final String? reason;

  /// The user hid it: it never plays.
  final bool hidden;

  /// The user deleted its trailer: it isn't downloaded again.
  final bool noDownload;

  const OfflineItem(
    this.key,
    this.title,
    this.system,
    this.state, {
    this.reason,
    this.hidden = false,
    this.noDownload = false,
  });

  /// Counts towards offline mode's progress.
  bool get wanted => state != OfflineItemState.skipped;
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

  /// Games the user hid (never played, so never saved).
  final GameListStore hidden;

  /// Games whose trailer the user deleted: not saved again until allowed.
  final GameListStore noDownload;

  OfflineSync(this.store, this.favorites, {GameListStore? hidden, GameListStore? noDownload})
    : hidden = hidden ?? GameListStore.hidden(),
      noDownload = noDownload ?? GameListStore.noDownload() {
    favorites.addListener(_onListsChanged);
    this.hidden.addListener(_onListsChanged);
    this.noDownload.addListener(_onListsChanged);
  }

  OfflineMode mode = OfflineMode.off;
  bool hd = true;

  /// Storage limit in bytes, null = no limit.
  int? maxBytes;

  final _queue = <PlayableEntry>[];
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

  /// Every game known so far, for the trailers screen: saved ones (even
  /// from earlier runs), every game with a trailer found this session,
  /// and the hidden and "don't download" lists.
  List<OfflineItem> get items {
    final out = <String, OfflineItem>{};
    OfflineItem item(
      String key,
      String title,
      String system,
      OfflineItemState state, {
      String? reason,
    }) => OfflineItem(
      key,
      title,
      system,
      state,
      reason: reason,
      hidden: hidden.contains(key),
      noDownload: noDownload.contains(key),
    );
    for (final t in store.items) {
      out[t.key] = item(t.key, t.title, t.system, OfflineItemState.saved);
    }
    for (final e in _seen.values) {
      final key = e.game.key;
      if (out.containsKey(key)) continue;
      final failed = _skipped[key];
      final notWanted = _whyNot(key);
      final (state, reason) = key == currentKey
          ? (OfflineItemState.downloading, null)
          : notWanted != null
          ? (OfflineItemState.skipped, notWanted)
          : failed != null
          ? (OfflineItemState.failed, failed)
          : (OfflineItemState.queued, null);
      out[key] = item(key, e.game.title, e.game.systemLabel, state, reason: reason);
    }
    for (final f in [...hidden.items, ...noDownload.items]) {
      if (out.containsKey(f.key)) continue;
      out[f.key] = item(f.key, f.title, f.system, OfflineItemState.skipped, reason: _whyNot(f.key));
    }
    return out.values.toList();
  }

  /// Why offline mode doesn't save this game, or null if it does.
  String? _whyNot(String key) {
    if (hidden.contains(key)) return 'Hidden, so it isn\'t downloaded';
    if (noDownload.contains(key)) return 'Not downloading: you deleted its trailer';
    return switch (mode) {
      OfflineMode.off => 'Offline mode is off',
      OfflineMode.favorites when !favorites.contains(key) =>
        'Not a favorite (offline mode saves favorites only)',
      _ => null,
    };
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

  bool wants(Game game) => _whyNot(game.key) == null;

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

  /// Favorites, hidden or "don't download" changed: drop what isn't
  /// wanted any more from the line, and line up what now is.
  void _onListsChanged() {
    _queue.removeWhere((e) {
      final drop = !wants(e.game);
      if (drop) _queued.remove(e.game.key);
      return drop;
    });
    for (final entry in _seen.values.toList()) {
      offer(entry);
    }
    notifyListeners();
  }

  ({String key, String title, String system}) _describe(String key) {
    final t = store[key];
    if (t != null) return (key: key, title: t.title, system: t.system);
    final g = _seen[key]?.game;
    if (g != null) return (key: key, title: g.title, system: g.systemLabel);
    final f = [...hidden.items, ...noDownload.items].where((f) => f.key == key).firstOrNull;
    return (key: key, title: f?.title ?? key, system: f?.system ?? '');
  }

  /// Tries again to save games whose download failed. Returns how many
  /// were lined up again.
  int retry(Iterable<String> keys) {
    var n = 0;
    for (final key in keys) {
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

  /// Deletes the saved trailers of [keys] and stops them downloading again
  /// (they still stream when online). Undo with [allowDownload].
  Future<void> deleteTrailers(Iterable<String> keys) async {
    final list = keys.toList();
    await noDownload.addAll(list.map(_describe));
    for (final key in list) {
      await store.remove(key);
    }
    full = false;
    notifyListeners();
  }

  Future<void> allowDownload(Iterable<String> keys) => noDownload.removeAll(keys);

  /// Hidden games never play. Their saved trailer (if any) stays until
  /// deleted separately.
  Future<void> hide(Iterable<String> keys) => hidden.addAll(keys.map(_describe));

  Future<void> unhide(Iterable<String> keys) => hidden.removeAll(keys);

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
            savedCount++;
            // Deleted or hidden while it was downloading.
            if (!wants(entry.game)) await store.remove(entry.game.key);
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
        cancelled: () => _stopped,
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
    favorites.removeListener(_onListsChanged);
    hidden.removeListener(_onListsChanged);
    noDownload.removeListener(_onListsChanged);
    for (final s in _subs) {
      s.cancel();
    }
    stop();
    super.dispose();
  }
}
