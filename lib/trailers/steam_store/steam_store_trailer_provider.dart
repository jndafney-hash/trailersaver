import '../../core/cache/json_cache.dart';
import '../../core/models/game.dart';
import '../../core/models/store.dart';
import '../../core/models/trailer.dart';
import '../../core/net/http_fetcher.dart';
import '../../core/net/rate_limiter.dart';
import '../../core/result.dart';
import 'steam_reviews.dart';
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

  String _key(String appId) => 'app:$appId';

  @override
  List<Trailer>? cached(Game game) => cachedForAppId(game.id);

  @override
  Future<Result<List<Trailer>>> trailersFor(Game game) => trailersForAppId(game.id);

  /// Cache-only answer for a Steam app id; null if unknown or expired.
  List<Trailer>? cachedForAppId(String appId) {
    final key = _key(appId);
    final hit = cache.get(key, trailersMaxAge);
    if (hit is List && hit.isNotEmpty) return _decode(hit);
    final empty = cache.get(key, noTrailerMaxAge);
    if (empty is List && empty.isEmpty) return const [];
    return null;
  }

  /// Trailers for a Steam app id: cache first, then the store API.
  Future<Result<List<Trailer>>> trailersForAppId(String appId) async {
    final hit = cachedForAppId(appId);
    if (hit != null) return Ok(hit);

    final uri = Uri.https('store.steampowered.com', '/api/appdetails', {
      'appids': appId,
      'cc': countryCode,
      'l': 'english',
    });
    final response = await fetcher.getJson(uri, limiter: limiter, forbiddenIsRateLimit: true);
    switch (response) {
      case Ok(:final value):
        final trailers = parseAppDetails(appId, value);
        cache.put(_key(appId), [for (final t in trailers) t.toJson()]);
        // Genres and year for the info card, from the same answer.
        final details = SteamDetails.fromAppDetails(appId, value);
        if (details != null) cache.put(SteamDetails.cacheKey(appId), details.toJson());
        return Ok(trailers);
      case Err(:final failure):
        // Offline: an old answer is better than none.
        final stale = cache.getStale(_key(appId));
        if (stale is List) return Ok(_decode(stale));
        return Err(failure);
    }
  }

  static List<Trailer> _decode(List<dynamic> list) => [
    for (final t in list) Trailer.fromJson(Map<String, dynamic>.from(t as Map)),
  ];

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
      String? file(String quality) => _pick(m['mp4'], quality) ?? _pick(m['webm'], quality);
      final trailer = Trailer(
        url: url,
        title: m['name'] as String?,
        thumbnail: _https(m['thumbnail']),
        hdFile: file('max'),
        sdFile: file('480'),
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
  static String? _pick(Object? formats, String quality) =>
      formats is Map ? _https(formats[quality]) : null;

  static String? _bestUrl(Map movie) {
    const pick = _pick;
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
