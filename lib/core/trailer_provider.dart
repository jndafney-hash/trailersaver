import 'models/game.dart';
import 'models/trailer.dart';
import 'result.dart';

/// Finds trailer URLs for games (Steam store API, IGDB, ...).
///
/// Implementations live in `lib/trailers/<name>/`, cache their results
/// (including "this game has no trailer") and never throw.
abstract interface class TrailerProvider {
  String get id;

  bool supports(Game game);

  /// Answer from the cache only, without touching the network.
  /// Returns null when the cache has no (fresh) entry for [game].
  List<Trailer>? cached(Game game);

  /// Cache first, then network. An empty list means the game has no trailer.
  Future<Result<List<Trailer>>> trailersFor(Game game);
}
