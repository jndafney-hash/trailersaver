import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trailersaver/core/models/game.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/core/net/rate_limiter.dart';
import 'package:trailersaver/core/result.dart';
import 'package:trailersaver/services/launch_uris.dart';
import 'package:trailersaver/trailers/steam_store/steam_store_trailer_provider.dart';

import '../helpers.dart';

Game steamGame(String id) => Game(
  sourceId: 'steam',
  id: id,
  title: 'App $id',
  store: Store.steam,
  launch: LaunchUris.steam(id),
);

void main() {
  group('parseAppDetails', () {
    test('prefers highlighted trailers, mp4 max over others, forces https', () {
      final t = SteamStoreTrailerProvider.parseAppDetails(
        '620',
        jsonDecode(fixture('appdetails_620.json')),
      );
      expect(t.map((e) => e.url), [
        'https://cdn.example/81613/movie_max.mp4',
        'https://cdn.example/81615/hls_264_master.m3u8',
      ]);
      expect(t.first.title, 'Portal 2 Trailer');
      expect(t.first.thumbnail, startsWith('https://'));
    });

    test('no movies or success:false gives an empty list', () {
      expect(
        SteamStoreTrailerProvider.parseAppDetails(
          '570',
          jsonDecode(fixture('appdetails_no_movies.json')),
        ),
        isEmpty,
      );
      expect(
        SteamStoreTrailerProvider.parseAppDetails(
          '440',
          jsonDecode(fixture('appdetails_failed.json')),
        ),
        isEmpty,
      );
      expect(SteamStoreTrailerProvider.parseAppDetails('1', 'garbage'), isEmpty);
    });
  });

  test('caches trailers and "no trailer" answers; offline uses stale', () async {
    final clock = FakeClock();
    final cache = await tempCache('trailers', clock);
    var calls = 0;
    var online = true;
    final provider = SteamStoreTrailerProvider(
      fetcher: fakeFetcher((req) async {
        calls++;
        if (!online) throw const SocketException('offline');
        final id = req.url.queryParameters['appids'];
        return json200(
          id == '620' ? fixture('appdetails_620.json') : fixture('appdetails_no_movies.json'),
        );
      }),
      cache: cache,
      limiter: RateLimiter(Duration.zero),
    );

    expect(provider.cached(steamGame('620')), isNull);
    expect((await provider.trailersFor(steamGame('620'))).valueOrNull, hasLength(2));
    expect((await provider.trailersFor(steamGame('570'))).valueOrNull, isEmpty);
    expect(provider.cached(steamGame('620')), hasLength(2));
    expect(provider.cached(steamGame('570')), isEmpty);
    expect(calls, 2);

    clock.advance(const Duration(days: 20)); // trailers expired, "none" still fresh
    expect(provider.cached(steamGame('620')), isNull);
    expect(provider.cached(steamGame('570')), isEmpty);

    online = false;
    expect((await provider.trailersFor(steamGame('620'))).valueOrNull, hasLength(2));
    final unknown = await provider.trailersFor(steamGame('999'));
    expect(unknown.failureOrNull?.kind, FailureKind.network);
  });

  test('store 403 is treated as rate limiting', () async {
    final provider = SteamStoreTrailerProvider(
      fetcher: fakeFetcher((_) async => http.Response('', 403)),
      cache: await tempCache('rl', FakeClock()),
      limiter: RateLimiter(Duration.zero, sleep: (_) async {}),
    );
    final r = await provider.trailersFor(steamGame('1'));
    expect(r.failureOrNull?.kind, FailureKind.rateLimited);
  });
}
