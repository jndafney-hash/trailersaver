import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trailersaver/core/models/game.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/core/models/trailer.dart';
import 'package:trailersaver/services/catalog.dart';
import 'package:trailersaver/services/favorites_store.dart';
import 'package:trailersaver/services/launch_uris.dart';
import 'package:trailersaver/services/offline_store.dart';
import 'package:trailersaver/services/offline_sync.dart';
import 'package:trailersaver/services/settings_store.dart';

PlayableEntry entry(String id) => PlayableEntry(
  Game(sourceId: 's', id: id, title: 'Game $id', store: Store.steam, launch: LaunchUris.steam(id)),
  [Trailer(url: 'https://cdn/$id.mp4')],
);

void main() {
  late Directory dir;
  final files = <String, List<int>>{};

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('offline_sync_test');
    files.clear();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<OfflineSync> sync() async {
    final client = MockClient((req) async {
      final body = files[req.url.toString()];
      if (body == null) return http.Response('missing', 404);
      return http.Response.bytes(Uint8List.fromList(body), 200);
    });
    final s = OfflineSync(
      await OfflineStore.open(dir, client),
      FavoritesStore(),
      FavoritesStore(prefsKey: FavoritesStore.hiddenKey),
    )..configure(const Settings(offlineMode: 'all'));
    return s;
  }

  Future<void> settle(OfflineSync s) async {
    for (var i = 0; i < 200 && s.busy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }

  OfflineItem item(OfflineSync s, String id) => s.items.firstWhere((i) => i.key == 'steam:$id');

  test('a failed download can be retried', () async {
    files['https://cdn/a.mp4'] = List.filled(2000, 1);
    final s = await sync();
    s.offer(entry('a'));
    s.offer(entry('b'));
    await settle(s);
    expect(item(s, 'a').state, OfflineItemState.saved);
    expect(item(s, 'b').state, OfflineItemState.failed);

    files['https://cdn/b.mp4'] = List.filled(2000, 2);
    expect(s.retry(['steam:b']), 1);
    await settle(s);
    expect(item(s, 'b').state, OfflineItemState.saved);
    expect(s.retryFailed(), 0);
  });

  test('deleting a trailer stops it downloading again until allowed', () async {
    files['https://cdn/a.mp4'] = List.filled(2000, 1);
    final s = await sync();
    s.offer(entry('a'));
    await settle(s);
    expect(s.store.has('steam:a'), isTrue);

    await s.deleteGames({'steam:a'});
    s.offer(entry('a'));
    await settle(s);
    expect(s.store.has('steam:a'), isFalse);
    expect(item(s, 'a').state, OfflineItemState.deleted);
    expect(item(s, 'a').hidden, isFalse, reason: 'deleting does not hide');

    await s.allowAgain({'steam:a'});
    await settle(s);
    expect(s.store.has('steam:a'), isTrue);
  });

  test('hiding keeps the saved trailer, stops new downloads, and shows up in the list', () async {
    files['https://cdn/a.mp4'] = List.filled(2000, 1);
    files['https://cdn/b.mp4'] = List.filled(2000, 1);
    final s = await sync();
    s.offer(entry('a'));
    await settle(s);
    await s.setHidden([
      item(s, 'a'),
      const OfflineItem('steam:b', 'Game b', '', OfflineItemState.queued),
    ], true);
    expect(s.hidden.keys, {'steam:a', 'steam:b'});

    s.offer(entry('b'));
    await settle(s);
    expect(s.store.has('steam:a'), isTrue, reason: 'hiding does not delete');
    expect(s.store.has('steam:b'), isFalse);
    expect(item(s, 'a').hidden, isTrue);
    expect(item(s, 'b').state, OfflineItemState.notSaving);

    await s.setHidden([item(s, 'b')], false);
    await settle(s);
    expect(s.store.has('steam:b'), isTrue);
  });
}
