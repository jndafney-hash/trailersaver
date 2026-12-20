import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/trailers/steam_store/steam_reviews.dart';

void main() {
  test('reads the review summary', () {
    final r = SteamRating.fromJson({
      'success': 1,
      'query_summary': {
        'review_score_desc': 'Very Positive',
        'total_positive': 940,
        'total_reviews': 1000,
      },
    })!;
    expect(r.label, 'Very Positive · 94%');
    expect(SteamRating.fromCache(r.toJson())!.label, r.label);
  });

  test('no reviews means no rating', () {
    expect(
      SteamRating.fromJson({
        'query_summary': {'review_score_desc': 'No user reviews', 'total_reviews': 0},
      }),
      isNull,
    );
    expect(SteamRating.fromCache(const <String, Object?>{}), isNull);
  });
}
