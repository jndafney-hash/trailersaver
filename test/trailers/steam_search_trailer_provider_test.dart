import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trailersaver/core/models/game.dart';
import 'package:trailersaver/core/models/launch_target.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/core/net/rate_limiter.dart';
import 'package:trailersaver/trailers/steam_store/steam_search_trailer_provider.dart';
import 'package:trailersaver/trailers/steam_store/steam_store_trailer_provider.dart';
import 'package:trailersaver/trailers/steam_store/title_match.dart';

import '../helpers.dart';

Game epic(String title) => Game(
  sourceId: 'winhanced',
  id: 'e1',
  title: title,
  store: Store.epic,
  launch: const UriLaunch('x://'),
);

void main() {
  test('normalizeTitle', () {
    expect(normalizeTitle('DOOM® Eternal – Deluxe Edition'), 'doom eternal');
    expect(
      normalizeTitle('The Witcher 3: Wild Hunt - Game of the Year Edition'),
      'witcher 3 wild hunt',
    );
    expect(normalizeTitle("Assassin's Creed® Origins"), 'assassins creed origins');
    expect(normalizeTitle('Ratchet & Clank'), 'ratchet and clank');
    expect(normalizeTitle('Halo 2'), isNot(normalizeTitle('Halo 3')));
  });

  test('bestMatch takes only an exact normalised title', () {
    final json = {
      'items': [
        {'type': 'app', 'name': 'Control Ultimate Edition', 'id': 870780},
        {'type': 'app', 'name': 'Control', 'id': 1},
      ],
    };
    expect(SteamSearchTrailerProvider.bestMatch('Control', json), '870780');
    expect(SteamSearchTrailerProvider.bestMatch('Controller Tester', json), isNull);
    expect(SteamSearchTrailerProvider.bestMatch('x', 'garbage'), isNull);
  });

  test('searches once, then uses the matched app\'s trailers; caches misses', () async {
    final clock = FakeClock();
    final calls = <String>[];
    final fetcher = fakeFetcher((req) async {
      calls.add(req.url.path);
      if (req.url.path.contains('storesearch')) {
        return req.url.queryParameters['term'] == 'Portal 2'
            ? json200('{"total":1,"items":[{"type":"app","name":"Portal 2","id":620}]}')
            : json200('{"total":0,"items":[]}');
      }
      return json200(fixture('appdetails_620.json'));
    });
    final limiter = RateLimiter(Duration.zero);
    final store = SteamStoreTrailerProvider(
      fetcher: fetcher,
      cache: await tempCache('st', clock),
      limiter: limiter,
    );
    final search = SteamSearchTrailerProvider(
      store: store,
      fetcher: fetcher,
      cache: await tempCache('sm', clock),
      limiter: limiter,
    );

    expect(search.supports(epic('Portal 2')), isTrue);
    expect(search.cached(epic('Portal 2')), isNull);
    expect((await search.trailersFor(epic('Portal 2'))).valueOrNull, hasLength(2));
    expect(search.cached(epic('Portal 2')), hasLength(2));
    expect((await search.trailersFor(epic('Not On Steam'))).valueOrNull, isEmpty);
    expect(search.cached(epic('Not On Steam')), isEmpty);
    expect(calls.where((c) => c.contains('storesearch')), hasLength(2));
  });

  test('network trouble is reported, not cached as "no trailer"', () async {
    final fetcher = fakeFetcher((_) async => http.Response('', 503));
    final limiter = RateLimiter(Duration.zero, sleep: (_) async {});
    final clock = FakeClock();
    final search = SteamSearchTrailerProvider(
      store: SteamStoreTrailerProvider(
        fetcher: fetcher,
        cache: await tempCache('a', clock),
        limiter: limiter,
      ),
      fetcher: fetcher,
      cache: await tempCache('b', clock),
      limiter: limiter,
    );
    expect((await search.trailersFor(epic('Hades'))).isOk, isFalse);
    expect(search.cached(epic('Hades')), isNull);
  });
}
