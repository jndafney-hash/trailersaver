import '../../core/cache/json_cache.dart';
import '../../core/net/http_fetcher.dart';
import '../../core/net/rate_limiter.dart';
import '../../core/result.dart';

/// Steam's user review summary for a game ("Very Positive", 94% of 12,345).
class SteamRating {
  final String summary;
  final int positive;
  final int total;
  const SteamRating(this.summary, this.positive, this.total);

  int get percent => total == 0 ? 0 : (positive * 100 / total).round();

  /// "Very Positive · 94%" (or just the summary when there are few reviews).
  String get label => total < 10 ? summary : '$summary · $percent%';

  /// Reads `query_summary` from Steam's appreviews answer; null if missing.
  static SteamRating? fromJson(Object? json) {
    final q = json is Map ? json['query_summary'] : null;
    if (q is! Map) return null;
    final desc = q['review_score_desc'];
    final total = q['total_reviews'];
    final positive = q['total_positive'];
    if (desc is! String || desc.isEmpty || total is! int || total == 0) return null;
    return SteamRating(desc, positive is int ? positive : 0, total);
  }

  Map<String, Object?> toJson() => {'s': summary, 'p': positive, 't': total};
  static SteamRating? fromCache(Object? v) => v is Map && v['s'] is String
      ? SteamRating(
          v['s'] as String,
          (v['p'] as num?)?.toInt() ?? 0,
          (v['t'] as num?)?.toInt() ?? 0,
        )
      : null;
}

/// Genres and release year from Steam's appdetails.
class SteamDetails {
  final List<String> genres;
  final int? year;

  /// First listed developer.
  final String? developer;

  /// Steam's one-paragraph blurb, as plain text.
  final String? description;

  /// Metacritic score (0-100), if Steam lists one.
  final int? metacritic;

  const SteamDetails(this.genres, this.year, {this.developer, this.description, this.metacritic});

  /// "Action, Adventure · 2019" (empty when nothing is known).
  String get label =>
      [if (genres.isNotEmpty) genres.take(2).join(', '), if (year != null) '$year'].join(' · ');

  static SteamDetails? fromAppDetails(String appId, Object? json) {
    final app = json is Map ? json[appId] : null;
    if (app is! Map || app['success'] != true) return null;
    final data = app['data'];
    if (data is! Map) return null;
    final genres = [
      for (final g in (data['genres'] is List ? data['genres'] as List : const []))
        if (g is Map && g['description'] is String) g['description'] as String,
    ];
    final date = data['release_date'];
    final text = date is Map ? date['date'] : null;
    final year = text is String
        ? int.tryParse(RegExp(r'(19|20)\d\d').firstMatch(text)?[0] ?? '')
        : null;
    final devs = data['developers'];
    final dev = devs is List && devs.isNotEmpty && devs.first is String
        ? (devs.first as String).trim()
        : null;
    final blurb = data['short_description'];
    final meta = data['metacritic'];
    final score = meta is Map ? (meta['score'] as num?)?.toInt() : null;
    return SteamDetails(
      genres,
      year,
      developer: dev == null || dev.isEmpty ? null : dev,
      description: blurb is String ? plainText(blurb) : null,
      metacritic: score,
    );
  }

  /// Steam's blurbs can hold HTML tags and entities.
  static String? plainText(String html) {
    const entities = {
      '&amp;': '&',
      '&quot;': '"',
      '&#39;': "'",
      '&apos;': "'",
      '&lt;': '<',
      '&gt;': '>',
      '&nbsp;': ' ',
    };
    var s = html.replaceAll(RegExp(r'<[^>]*>'), ' ');
    entities.forEach((k, v) => s = s.replaceAll(k, v));
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s.isEmpty ? null : s;
  }

  Map<String, Object?> toJson() => {
    'g': genres,
    'y': ?year,
    'dev': ?developer,
    'd': ?description,
    'm': ?metacritic,
  };
  static SteamDetails? fromCache(Object? v) => v is Map && v['g'] is List
      ? SteamDetails(
          [for (final g in v['g'] as List) '$g'],
          (v['y'] as num?)?.toInt(),
          developer: v['dev'] is String ? v['dev'] as String : null,
          description: v['d'] is String ? v['d'] as String : null,
          metacritic: (v['m'] as num?)?.toInt(),
        )
      : null;

  /// v2: with developer, blurb and Metacritic (older entries lack them, so
  /// they are looked up again).
  static String cacheKey(String appId) => 'details2:$appId';
}

/// Looks up (and caches for a week) Steam review summaries. Goes through
/// the shared store rate limiter like every other Steam store request.
class SteamReviews {
  static const maxAge = Duration(days: 7);

  final HttpFetcher fetcher;
  final JsonCache cache;
  final RateLimiter limiter;
  SteamReviews({required this.fetcher, required this.cache, required this.limiter});

  String _key(String appId) => 'reviews:$appId';

  Future<SteamRating?> ratingFor(String appId) async {
    final hit = cache.get(_key(appId), maxAge);
    if (hit != null) return SteamRating.fromCache(hit);
    final uri = Uri.https('store.steampowered.com', '/appreviews/$appId', {
      'json': '1',
      'language': 'all',
      'purchase_type': 'all',
      'num_per_page': '0',
    });
    final response = await fetcher.getJson(uri, limiter: limiter, forbiddenIsRateLimit: true);
    switch (response) {
      case Ok(:final value):
        final rating = SteamRating.fromJson(value);
        cache.put(_key(appId), rating?.toJson() ?? const <String, Object?>{});
        return rating;
      case Err():
        return SteamRating.fromCache(cache.getStale(_key(appId)));
    }
  }

  /// Genres and year: from what the trailer lookup already saved, else one
  /// appdetails request (cached a month).
  Future<SteamDetails?> detailsFor(String appId) async {
    final key = SteamDetails.cacheKey(appId);
    final hit = cache.get(key, const Duration(days: 30));
    if (hit != null) return SteamDetails.fromCache(hit);
    final uri = Uri.https('store.steampowered.com', '/api/appdetails', {
      'appids': appId,
      'l': 'english',
    });
    final response = await fetcher.getJson(uri, limiter: limiter, forbiddenIsRateLimit: true);
    switch (response) {
      case Ok(:final value):
        final details = SteamDetails.fromAppDetails(appId, value);
        cache.put(key, details?.toJson() ?? const <String, Object?>{});
        return details;
      case Err():
        return SteamDetails.fromCache(cache.getStale(key));
    }
  }
}
