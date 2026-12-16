import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trailersaver/core/models/launch_target.dart';
import 'package:trailersaver/core/result.dart';
import 'package:trailersaver/sources/steam/steam_id.dart';
import 'package:trailersaver/sources/steam/steam_library_source.dart';

import '../helpers.dart';

void main() {
  group('SteamIdInput.parse', () {
    test('accepts id64, profile URLs and vanity names', () {
      expect((SteamIdInput.parse(' 76561198000000001 ') as SteamId64).value,
          '76561198000000001');
      expect(
          (SteamIdInput.parse('https://steamcommunity.com/profiles/76561198000000001/')
                  as SteamId64)
              .value,
          '76561198000000001');
      expect((SteamIdInput.parse('https://steamcommunity.com/id/gaben/') as VanityName).value,
          'gaben');
      expect((SteamIdInput.parse('gaben') as VanityName).value, 'gaben');
      expect(SteamIdInput.parse('  '), isNull);
    });
  });

  test('parses owned games and builds steam:// launch URIs', () {
    final r = SteamLibrarySource.parseOwnedGames(jsonDecode(fixture('owned_games.json')));
    final games = r.valueOrNull!;
    expect(games.map((g) => g.title), ['Portal 2', 'Dota 2', 'Team Fortress 2']);
    expect((games.first.launch as UriLaunch).uri, 'steam://rungameid/620');
  });

  test('private profile (empty response) gives a helpful error', () {
    final r = SteamLibrarySource.parseOwnedGames({'response': {}});
    expect(r.failureOrNull?.kind, FailureKind.notFound);
    expect(r.failureOrNull?.message, contains('Public'));
  });

  test('uses cache, refreshes when stale, falls back to stale when offline',
      () async {
    final clock = FakeClock();
    final cache = await tempCache('lib', clock);
    var online = true;
    var calls = 0;
    final source = SteamLibrarySource(
      fetcher: fakeFetcher((req) async {
        calls++;
        expect(req.url.queryParameters['steamid'], '76561198000000001');
        if (!online) throw const SocketException('offline');
        return json200(fixture('owned_games.json'));
      }),
      cache: cache,
      apiKey: 'KEY',
      steamIdInput: '76561198000000001',
    );

    expect((await source.loadGames()).valueOrNull, hasLength(3));
    expect((await source.loadGames()).valueOrNull, hasLength(3));
    expect(calls, 1, reason: 'second load is served from cache');

    clock.advance(const Duration(days: 2));
    online = false;
    final offline = await source.loadGames();
    expect(offline.valueOrNull, hasLength(3), reason: 'stale cache when offline');
  });

  test('offline with no cache reports a network failure', () async {
    final source = SteamLibrarySource(
      fetcher: fakeFetcher((_) async => throw const SocketException('offline')),
      cache: await tempCache('empty', FakeClock()),
      apiKey: 'KEY',
      steamIdInput: '76561198000000001',
    );
    expect((await source.loadGames()).failureOrNull?.kind, FailureKind.network);
  });

  test('resolves a vanity name before loading', () async {
    final source = SteamLibrarySource(
      fetcher: fakeFetcher((req) async {
        if (req.url.path.contains('ResolveVanityURL')) {
          return json200('{"response":{"steamid":"76561198000000009","success":1}}');
        }
        expect(req.url.queryParameters['steamid'], '76561198000000009');
        return json200(fixture('owned_games.json'));
      }),
      cache: await tempCache('vanity', FakeClock()),
      apiKey: 'KEY',
      steamIdInput: 'someone',
    );
    expect((await source.loadGames()).valueOrNull, hasLength(3));
  });

  test('bad key is explained', () async {
    final source = SteamLibrarySource(
      fetcher: fakeFetcher((_) async => http.Response('', 401)),
      cache: await tempCache('badkey', FakeClock()),
      apiKey: 'WRONG',
      steamIdInput: '76561198000000001',
    );
    final f = (await source.loadGames()).failureOrNull!;
    expect(f.kind, FailureKind.unauthorized);
    expect(f.message, contains('API key'));
  });
}
