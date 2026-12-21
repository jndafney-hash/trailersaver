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

  test('genres and year from appdetails', () {
    final d = SteamDetails.fromAppDetails('620', {
      '620': {
        'success': true,
        'data': {
          'genres': [
            {'id': '1', 'description': 'Action'},
            {'id': '25', 'description': 'Adventure'},
            {'id': '9', 'description': 'Puzzle'},
          ],
          'release_date': {'coming_soon': false, 'date': '18 Apr, 2011'},
          'developers': ['Valve'],
          'short_description': 'The &quot;Perpetual Testing Initiative&quot; <b>is</b> back.',
          'metacritic': {'score': 95, 'url': 'x'},
        },
      },
    })!;
    expect(d.label, 'Action, Adventure · 2011');
    expect(d.developer, 'Valve');
    expect(d.description, 'The "Perpetual Testing Initiative" is back.');
    expect(d.metacritic, 95);
    final again = SteamDetails.fromCache(d.toJson())!;
    expect(again.label, d.label);
    expect(again.description, d.description);
    expect(again.metacritic, 95);
    expect(
      SteamDetails.fromAppDetails('1', {
        '1': {'success': false},
      }),
      isNull,
    );
  });
}
