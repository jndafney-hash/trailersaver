import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/library_source.dart';
import '../core/log.dart';
import '../core/models/game.dart';
import '../core/models/install_state.dart';
import '../core/models/store.dart';
import '../core/models/trailer.dart';
import '../core/result.dart';
import '../core/trailer_provider.dart';

/// A game that has at least one trailer.
class PlayableEntry {
  final Game game;
  final List<Trailer> trailers;
  const PlayableEntry(this.game, this.trailers);
}

enum CatalogStatus { idle, loadingLibrary, findingTrailers, done, failed }

/// Collects games from all sources, finds their trailers and publishes
/// playable entries as soon as each one is known, so playback can start
/// long before a big library has been fully checked.
class Catalog extends ChangeNotifier {
  /// After this many network failures in a row we assume we're offline and
  /// stop looking things up; cached trailers keep playing.
  static const offlineThreshold = 5;

  final List<LibrarySource> sources;
  final List<TrailerProvider> providers;
  final Random _random;

  /// On: every owned game. Off: installed games only (games whose install
  /// state is unknown are kept, so nothing vanishes by mistake).
  final bool discoveryMode;

  /// Stores the user switched off in settings ("Systems").
  final Set<Store> disabledStores;

  /// When set, only games whose [Game.key] is in here play.
  final Set<String>? onlyKeys;

  /// Games the user hid ([Game.key]): never played.
  final Set<String> excludedKeys;

    /// Battery saver: once there are enough trailers to keep shuffling,
  /// stop looking up more (saves network and battery; resumes next time).
  final bool Function()? holdLookups;
  static const enoughWhenSaving = 25;

  /// A trailer saved on this PC for the game, if any (offline mode).
  final Trailer? Function(Game game)? savedTrailer;

  Catalog({
    required this.sources,
    required this.providers,
    this.discoveryMode = true,
    this.disabledStores = const {},
    this.onlyKeys,
    this.excludedKeys = const {},
    this.savedTrailer,
      this.holdLookups,
    Random? random,
  }) : _random = random ?? Random();

  CatalogStatus status = CatalogStatus.idle;

  /// Shown to the user; set when something went wrong but we carried on.
  String? message;
  int totalGames = 0;
  int checkedGames = 0;
  final List<PlayableEntry> entries = [];

  final _added = StreamController<PlayableEntry>.broadcast();

  /// Entries as they are found. Read [entries] first for ones already found.
  Stream<PlayableEntry> get added => _added.stream;

  bool _cancelled = false;
  bool _disposed = false;

  Future<void> load({bool forceRefresh = false}) async {
    status = CatalogStatus.loadingLibrary;
    _notify();

    final games = <Game>[];
    final problems = <String>[];
    for (final source in sources) {
      final result = await source.loadGames(forceRefresh: forceRefresh);
      switch (result) {
        case Ok(:final value):
          games.addAll(value);
        case Err(:final failure):
          log('${source.displayName} failed: $failure');
          problems.add('${source.displayName}: ${failure.message}');
      }
      if (_cancelled) return;
    }
    final only = onlyKeys;
    if (only != null && games.isNotEmpty) {
      games.removeWhere((g) => !only.contains(g.key));
      if (games.isEmpty) {
        problems.add('No favorites yet. Press Ⓨ (or F) during a trailer to add one.');
      }
    }
    if (excludedKeys.isNotEmpty && games.isNotEmpty) {
      games.removeWhere((g) => excludedKeys.contains(g.key));
      if (games.isEmpty) problems.add('Every game is hidden. Unhide some in settings.');
    }
    if (disabledStores.isNotEmpty && games.isNotEmpty) {
      games.removeWhere((g) => disabledStores.contains(g.store));
      if (games.isEmpty) problems.add('All systems with games are switched off in settings.');
    }
    if (!discoveryMode && games.isNotEmpty) {
      final known = games.where((g) => g.installState != InstallState.unknown);
      if (known.isEmpty) {
        problems.add(
          'Couldn\'t tell which games are installed (Steam wasn\'t '
          'found on this PC), so all games are shown.',
        );
      } else {
        games.removeWhere((g) => g.isNotInstalled);
        if (games.isEmpty) problems.add('None of your games are installed.');
      }
    }
    if (games.isEmpty) {
      status = CatalogStatus.failed;
      message = problems.isEmpty ? 'No games found.' : problems.join('\n');
      _notify();
      return;
    }
    message = problems.isEmpty ? null : problems.join('\n');
    totalGames = games.length;
    status = CatalogStatus.findingTrailers;
    _notify();

    // Pass 1: everything we can answer without the network.
    final toFetch = <(Game, TrailerProvider)>[];
    for (final game in games) {
      if (game.trailers.isNotEmpty) {
        _found(game, game.trailers);
        continue;
      }
      final provider = providers.where((p) => p.supports(game)).firstOrNull;
      if (provider == null) {
        checkedGames++;
        continue;
      }
      final cached = provider.cached(game);
      final saved = (cached == null || cached.isEmpty) ? savedTrailer?.call(game) : null;
      if (saved != null) {
        // Kept for offline: playable even when the lookup has expired and
        // there's no internet to redo it.
        _found(game, [saved]);
      } else if (cached != null) {
        _found(game, cached);
      } else {
        toFetch.add((game, provider));
      }
    }
    _notify();

    // Pass 2: look up the rest, in random order so new trailers show up
    // from all over the library rather than alphabetically.
    toFetch.shuffle(_random);
    var networkFailuresInARow = 0;
    var looked = 0;
    for (final (game, provider) in toFetch) {
      if (entries.length >= enoughWhenSaving && (holdLookups?.call() ?? false)) {
        log('Battery saver: skipping ${toFetch.length - looked} trailer lookups');
        break;
      }
      looked++;
      if (_cancelled) return;
      final result = await provider.trailersFor(game);
      if (_cancelled) return;
      switch (result) {
        case Ok(:final value):
          networkFailuresInARow = 0;
          _found(game, value);
        case Err(:final failure):
          checkedGames++;
          if (failure.kind == FailureKind.network || failure.kind == FailureKind.rateLimited) {
            if (++networkFailuresInARow >= offlineThreshold) {
              message =
                  'Can\'t reach the Steam store right now; playing the '
                  'trailers found so far (${toFetch.length - looked} games not '
                  'checked yet).';
              break;
            }
          }
      }
      if (networkFailuresInARow >= offlineThreshold) break;
      _notify();
    }
    status = CatalogStatus.done;
    _notify();
  }

  void _found(Game game, List<Trailer> trailers) {
    checkedGames++;
    if (trailers.isEmpty) return;
    final entry = PlayableEntry(game, trailers);
    entries.add(entry);
    _added.add(entry);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _cancelled = true;
    _disposed = true;
    _added.close();
    super.dispose();
  }
}
