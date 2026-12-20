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
}
