import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/core/library_source.dart';
import 'package:trailersaver/core/models/install_state.dart';
import 'package:trailersaver/core/models/launch_target.dart';
import 'package:trailersaver/core/models/game.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/core/models/trailer.dart';
import 'package:trailersaver/core/result.dart';
import 'package:trailersaver/core/trailer_provider.dart';
import 'package:trailersaver/services/catalog.dart';
import 'package:trailersaver/services/launch_uris.dart';

Game g(String id, [InstallState state = InstallState.unknown]) => Game(
  sourceId: 'fake',
  id: id,
  title: id,
  store: Store.steam,
  launch: LaunchUris.steam(id),
  installState: state,
);

class FakeSource implements LibrarySource {
  final Result<List<Game>> result;
  FakeSource(this.result);
  @override
  String get id => 'fake';
  @override
  String get displayName => 'Fake';
  @override
  Future<Result<List<Game>>> loadGames({bool forceRefresh = false}) async => result;
}

class FakeProvider implements TrailerProvider {
  final Map<String, List<Trailer>> cache;
  final Result<List<Trailer>> Function(Game) fetch;
  final fetched = <String>[];
  FakeProvider(this.cache, this.fetch);
  @override
  String get id => 'fake';
  @override
  bool supports(Game game) => true;
  @override
  List<Trailer>? cached(Game game) => cache[game.id];
  @override
  Future<Result<List<Trailer>>> trailersFor(Game game) async {
    fetched.add(game.id);
    return fetch(game);
  }
}

const t1 = Trailer(url: 'https://x/1.mp4');

void main() {
  test('cached games are published first; games without trailers are skipped', () async {
    final provider = FakeProvider({
      'a': [t1],
      'b': [],
    }, (game) => Ok(game.id == 'c' ? [t1] : []));
    final catalog = Catalog(
      sources: [
        FakeSource(Ok([g('a'), g('b'), g('c'), g('d')])),
      ],
      providers: [provider],
      random: Random(0),
    );
    final order = <String>[];
    catalog.added.listen((e) => order.add(e.game.id));
    await catalog.load();
    await Future<void>.delayed(Duration.zero);
    expect(order, ['a', 'c']);
    expect(provider.fetched.toSet(), {'c', 'd'});
    expect(catalog.checkedGames, 4);
    expect(catalog.status, CatalogStatus.done);
  });

  test('stops looking up after repeated network failures', () async {
    final provider = FakeProvider({
      'a': [t1],
    }, (_) => const Err(Failure(FailureKind.network, 'offline')));
    final catalog = Catalog(
      sources: [
        FakeSource(Ok([for (var i = 0; i < 50; i++) g('$i'), g('a')])),
      ],
      providers: [provider],
    );
    await catalog.load();
    expect(provider.fetched, hasLength(Catalog.offlineThreshold));
    expect(catalog.entries.map((e) => e.game.id), ['a']);
    expect(catalog.message, contains('Can\'t reach'));
    expect(catalog.status, CatalogStatus.done);
  });

  test('source failure with no games fails with its message', () async {
    final catalog = Catalog(
      sources: [FakeSource(const Err(Failure(FailureKind.unauthorized, 'bad key')))],
      providers: [],
    );
    await catalog.load();
    expect(catalog.status, CatalogStatus.failed);
    expect(catalog.message, contains('bad key'));
  });

  group('Discovery Mode', () {
    final games = [g('in', InstallState.installed), g('out', InstallState.notInstalled)];
    final allHaveTrailers = FakeProvider({
      'in': [t1],
      'out': [t1],
    }, (_) => const Ok([]));

    test('on: every game, uninstalled included', () async {
      final c = Catalog(
        sources: [FakeSource(Ok(games))],
        providers: [allHaveTrailers],
        discoveryMode: true,
      );
      await c.load();
      expect(c.entries.map((e) => e.game.id).toSet(), {'in', 'out'});
    });

    test('off: installed games only', () async {
      final c = Catalog(
        sources: [FakeSource(Ok(games))],
        providers: [allHaveTrailers],
        discoveryMode: false,
      );
      await c.load();
      expect(c.entries.map((e) => e.game.id), ['in']);
    });

    test('off but install state unknown: keeps everything and says why', () async {
      final c = Catalog(
        sources: [
          FakeSource(Ok([g('in'), g('out')])),
        ],
        providers: [allHaveTrailers],
        discoveryMode: false,
      );
      await c.load();
      expect(c.entries, hasLength(2));
      expect(c.message, contains('installed'));
    });
  });

  test('systems switches and favorites-only filter games', () async {
    Game s(String id, Store store) =>
        Game(sourceId: 'w', id: id, title: id, store: store, launch: const UriLaunch('x://'));
    final games = [s('1', Store.steam), s('2', Store.playstation), s('3', Store.epic)];
    final provider = FakeProvider({
      '1': [t1],
      '2': [t1],
      '3': [t1],
    }, (_) => const Ok([]));

    final noPs = Catalog(
      sources: [FakeSource(Ok(games))],
      providers: [provider],
      disabledStores: {Store.playstation},
    );
    await noPs.load();
    expect(noPs.entries.map((e) => e.game.id).toSet(), {'1', '3'});

    final favs = Catalog(
      sources: [FakeSource(Ok(games))],
      providers: [provider],
      onlyKeys: {'epic:3'},
    );
    await favs.load();
    expect(favs.entries.map((e) => e.game.id), ['3']);

    final hidden = Catalog(
      sources: [FakeSource(Ok(games))],
      providers: [provider],
      excludedKeys: {'epic:3'},
    );
    await hidden.load();
    expect(hidden.entries.map((e) => e.game.id), isNot(contains('3')));

    final none = Catalog(sources: [FakeSource(Ok(games))], providers: [provider], onlyKeys: {});
    await none.load();
    expect(none.status, CatalogStatus.failed);
    expect(none.message, contains('favorites'));
  });

  test('a trailer saved for offline makes a game playable without a lookup', () async {
    const saved = Trailer(url: 'https://x/saved.m3u8');
    final provider = FakeProvider({}, (_) => const Err(Failure(FailureKind.network, 'offline')));
    final c = Catalog(
      sources: [
        FakeSource(Ok([g('kept'), g('other')])),
      ],
      providers: [provider],
      savedTrailer: (game) => game.id == 'kept' ? saved : null,
    );
    await c.load();
    expect(c.entries.map((e) => e.game.id), ['kept']);
    expect(c.entries.single.trailers, [saved]);
    expect(provider.fetched, ['other']);
  });

  test('battery saver stops lookups once there are enough trailers', () async {
    final cached = {
      for (var i = 0; i < Catalog.enoughWhenSaving; i++) 'c$i': [t1],
    };
    final provider = FakeProvider(cached, (_) => Ok([t1]));
    final c = Catalog(
      sources: [
        FakeSource(Ok([for (final k in cached.keys) g(k), g('x'), g('y')])),
      ],
      providers: [provider],
      holdLookups: () => true,
    );
    await c.load();
    expect(provider.fetched, isEmpty);
    expect(c.entries, hasLength(Catalog.enoughWhenSaving));
  });
}
