import '../../core/cache/json_cache.dart';
import '../../core/models/game.dart';
import '../../core/models/store.dart';
import '../../core/models/trailer.dart';
import '../../core/net/http_fetcher.dart';
import '../../core/net/rate_limiter.dart';
import '../../core/result.dart';
import '../../core/trailer_provider.dart';
import 'steam_store_trailer_provider.dart';
import 'title_match.dart';

/// Trailers for games from other stores (Epic, GOG, Xbox, PS5...) by finding
/// the same game on the Steam store by name, then using its trailers.
///
/// Only an exact (normalised) title match counts. Matches and "not on
/// Steam" answers are cached, so each title is searched once in a while.
class SteamSearchTrailerProvider implements TrailerProvider {
  static const matchMaxAge = Duration(days: 30);

  final SteamStoreTrailerProvider store;
  final HttpFetcher fetcher;
  final JsonCache cache;
  final RateLimiter limiter;
  final String countryCode;

  SteamSearchTrailerProvider({
    required this.store,
    required this.fetcher,
    required this.cache,
    required this.limiter,
    this.countryCode = 'us',
  });

  @override
  String get id => 'steam_search';

  @override
  bool supports(Game game) =>
      game.store != Store.steam && game.store != Store.emulated && game.store != Store.other;

  String _key(Game game) => matchKey(game);
  static String matchKey(Game game) => matchKeyFor(game.title);
  static String matchKeyFor(String title) => 'match:${normalizeTitle(title)}';

  /// The Steam app id found earlier for a non-Steam game, if any (no lookup).
  static String? cachedAppId(JsonCache cache, Game game) {
    final v = cache.getStale(matchKey(game));
    return v is String && v.isNotEmpty ? v : null;
  }

  @override
  List<Trailer>? cached(Game game) {
    final match = cache.get(_key(game), matchMaxAge);
    if (match == null) return null;
    if (match == '') return const []; // known: not on Steam
    return store.cachedForAppId(match as String);
  }

  @override
  Future<Result<List<Trailer>>> trailersFor(Game game) async {
    final appId = await _findAppId(game);
    return switch (appId) {
      Ok(value: null) => const Ok([]),
      Ok(:final value) => store.trailersForAppId(value!),
      Err(:final failure) => Err(failure),
    };
  }

  Future<Result<String?>> _findAppId(Game game) async {
    final key = _key(game);
    final known = cache.get(key, matchMaxAge);
    if (known is String) return Ok(known.isEmpty ? null : known);

    final uri = Uri.https('store.steampowered.com', '/api/storesearch/', {
      'term': game.title,
      'l': 'english',
      'cc': countryCode,
    });
    final response = await fetcher.getJson(uri, limiter: limiter, forbiddenIsRateLimit: true);
    switch (response) {
      case Err(:final failure):
        final stale = cache.getStale(key);
        if (stale is String) return Ok(stale.isEmpty ? null : stale);
        return Err(failure);
      case Ok(:final value):
        final appId = bestMatch(game.title, value);
        cache.put(key, appId ?? '');
        return Ok(appId);
    }
  }

  /// The app id of the search result whose title matches exactly (after
  /// normalising), or null.
  static String? bestMatch(String title, Object? searchJson) {
    final items = searchJson is Map ? searchJson['items'] : null;
    if (items is! List) return null;
    final wanted = normalizeTitle(title);
    if (wanted.isEmpty) return null;
    for (final item in items) {
      if (item is! Map || item['type'] != 'app') continue;
      final name = item['name'];
      if (name is String && normalizeTitle(name) == wanted && item['id'] != null) {
        return '${item['id']}';
      }
    }
    return null;
  }
}
