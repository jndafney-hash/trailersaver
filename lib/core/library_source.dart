import 'models/game.dart';
import 'result.dart';

/// A library of games the user owns (Steam, Playnite export, ES-DE, ...).
///
/// Implementations live in `lib/sources/<name>/`, cache their results and
/// never throw: every error comes back as an [Err].
abstract interface class LibrarySource {
  /// Stable id, e.g. "steam". Used in cache keys and [Game.sourceId].
  String get id;

  String get displayName;

  Future<Result<List<Game>>> loadGames({bool forceRefresh = false});
}
