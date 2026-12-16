import '../../core/cache/json_cache.dart';
import '../../core/models/game.dart';
import '../../core/models/store.dart';
import '../../core/models/trailer.dart';
import '../../core/net/http_fetcher.dart';
import '../../core/net/rate_limiter.dart';
import '../../core/result.dart';
import '../../core/trailer_provider.dart';

/// Trailers from the Steam store's appdetails endpoint.
///
/// That endpoint allows roughly 200 requests per 5 minutes, so every call
/// goes through one shared [RateLimiter]. Results, including "no trailer",
/// are cached so each game is only looked up once in a while.
class SteamStoreTrailerProvider implements TrailerProvider {
  static const trailersMaxAge = Duration(days: 14);
  static const noTrailerMaxAge = Duration(days: 30);

  final HttpFetcher fetcher;
  final JsonCache cache;
  final RateLimiter limiter;

  /// Store region/language; affects which trailers are listed.
  final String countryCode;

  SteamStoreTrailerProvider({
    required this.fetcher,
    required this.cache,
    RateLimiter? limiter,
    this.countryCode = 'us',
  }) : limiter = limiter ?? RateLimiter(const Duration(milliseconds: 1600));

  @override
  String get id => 'steam_store';

  @override
  bool supports(Game game) => game.store == Store.steam;

  String _key(Game game) => 'app:${game.id}';

  @override
  List<Trailer>? cached(Game game) {
    final key = _key(game);
    final hit = cache.get(key, trailersMaxAge);
    if (hit is List && hit.isNotEmpty) return _decode(hit);
    final empty = cache.get(key, noTrailerMaxAge);
    if (empty is List && empty.isEmpty) return const [];
    return null;
  }

  @override
  Future<Result<List<Trailer>>> trailersFor(Game game) async {
    final hit = cached(game);
    if (hit != null) return Ok(hit);

    final uri = Uri.https('store.steampowered.com', '/api/appdetails',
        {'appids': game.id, 'cc': countryCode, 'l': 'english'});
    final response =
        await fetcher.getJson(uri, limiter: limiter, forbiddenIsRateLimit: true);
    switch (response) {
      case Ok(:final value):
        final trailers = parseAppDetails(game.id, value);
        cache.put(_key(game), [for (final t in trailers) t.toJson()]);
        return Ok(trailers);
      case Err(:final failure):
        // Offline: an old answer is better than none.
        final stale = cache.getStale(_key(game));
        if (stale is List) return Ok(_decode(stale));
        return Err(failure);
    }
  }

  static List<Trailer> _decode(List<dynamic> list) =>
      [for (final t in list) Trailer.fromJson(Map<String, dynamic>.from(t as Map))];

  /// Extracts trailers from an appdetails response. Delisted or region-locked
  /// apps (`success: false`) and apps without movies give an empty list.
  static List<Trailer> parseAppDetails(String appId, Object? json) {
    final app = json is Map ? json[appId] : null;
    if (app is! Map || app['success'] != true) return const [];
    final data = app['data'];
    final movies = data is Map ? data['movies'] : null;
    if (movies is! List) return const [];

    final all = <Trailer>[];
    final highlighted = <Trailer>[];
    for (final m in movies) {
      if (m is! Map) continue;
      final url = _bestUrl(m);
      if (url == null) continue;
      final trailer = Trailer(
        url: url,
        title: m['name'] as String?,
        thumbnail: _https(m['thumbnail']),
      );
      all.add(trailer);
      if (m['highlight'] == true) highlighted.add(trailer);
    }
    // Steam flags the main trailers as highlights; prefer those over
    // gameplay snippets and update videos when there are any.
    return highlighted.isEmpty ? all : highlighted;
  }

  /// Picks the best stream: plain MP4 first (most reliable), then the
  /// adaptive HLS/DASH streams newer trailers use, then WebM.
  static String? _bestUrl(Map movie) {
    String? pick(Object? formats, String quality) =>
        formats is Map ? _https(formats[quality]) : null;
    return pick(movie['mp4'], 'max') ??
        pick(movie['mp4'], '480') ??
        _https(movie['hls_h264']) ??
        _https(movie['dash_h264']) ??
        pick(movie['webm'], 'max') ??
        pick(movie['webm'], '480');
  }

  static String? _https(Object? url) {
    if (url is! String || url.isEmpty) return null;
    return url.startsWith('http://') ? 'https://${url.substring(7)}' : url;
  }
}
