import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trailersaver/core/models/game.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/core/models/trailer.dart';
import 'package:trailersaver/services/launch_uris.dart';
import 'package:trailersaver/services/offline_store.dart';

Game game(String id) => Game(
  sourceId: 's',
  id: id,
  title: 'Game $id',
  store: Store.steam,
  launch: LaunchUris.steam(id),
);

void main() {
  late Directory dir;
  final requests = <String>[];
  final files = <String, List<int>>{};

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('offline_test');
    requests.clear();
    files.clear();
  });
  tearDown(() => dir.delete(recursive: true));

  http.Client client() => MockClient((req) async {
    requests.add(req.url.toString());
    final body = files[req.url.toString()];
    if (body == null) return http.Response('missing', 404);
    return http.Response.bytes(Uint8List.fromList(body), 200);
  });

  test('saves a plain video file, picking HD or the smaller one', () async {
    files['https://cdn/hd.mp4'] = List.filled(3000, 1);
    files['https://cdn/sd.mp4'] = List.filled(1000, 2);
    final store = await OfflineStore.open(dir, client());
    const t = Trailer(
      url: 'https://cdn/x.m3u8',
      hdFile: 'https://cdn/hd.mp4',
      sdFile: 'https://cdn/sd.mp4',
    );

    expect(await store.save(game('1'), t, hd: false), SaveOutcome.saved);
    expect(store.totalBytes, 1000);
    expect(File(store.pathFor('steam:1')!).lengthSync(), 1000);
    expect(requests, ['https://cdn/sd.mp4']);

    // Survives a restart.
    final again = await OfflineStore.open(dir, client());
    expect(again.has('steam:1'), isTrue);
    expect(again['steam:1']!.title, 'Game 1');
  });

  test('saves an HLS stream as one joined video file', () async {
    files['https://cdn/m.m3u8'] =
        '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=1280x720
v/720.m3u8
'''
            .codeUnits;
    files['https://cdn/v/720.m3u8'] =
        '#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n#EXTINF:4,\ns1.m4s\n#EXT-X-ENDLIST\n'.codeUnits;
    files['https://cdn/v/init.mp4'] = List.filled(10, 0);
    files['https://cdn/v/s1.m4s'] = List.filled(500, 0);
    final store = await OfflineStore.open(dir, client());

    expect(
      await store.save(game('2'), const Trailer(url: 'https://cdn/m.m3u8'), hd: true),
      SaveOutcome.saved,
    );
    // Joined into one plain video file; the pieces are gone.
    final path = store.pathFor('steam:2')!;
    expect(path, endsWith('video.mp4'));
    expect(File(path).lengthSync(), 510);
    expect(store['steam:2']!.bytes, 510);
    expect(store.audioPathFor('steam:2'), isNull);
    expect(File(path).parent.listSync().map((e) => e.uri.pathSegments.last), ['video.mp4']);
  });

  test('respects the storage limit, cleans up, and wipes', () async {
    files['https://cdn/big.mp4'] = List.filled(5 * 1024 * 1024, 0);
    files['https://cdn/small.mp4'] = List.filled(1000, 0);
    final store = await OfflineStore.open(dir, client());

    expect(
      await store.save(
        game('3'),
        const Trailer(url: 'https://cdn/big.mp4'),
        hd: true,
        maxTotalBytes: 2 * 1024 * 1024,
      ),
      SaveOutcome.full,
    );
    expect(store.count, 0);
    expect(dir.listSync(recursive: true).whereType<File>(), isEmpty);

    expect(
      await store.save(game('4'), const Trailer(url: 'https://cdn/small.mp4'), hd: true),
      SaveOutcome.saved,
    );
    expect(store.count, 1);
    await store.wipe();
    expect(store.count, 0);
    expect(store.totalBytes, 0);
  });

  test('DASH-only trailers and failed downloads are reported, not saved', () async {
    final store = await OfflineStore.open(dir, client());
    expect(
      await store.save(game('5'), const Trailer(url: 'https://cdn/a.mpd'), hd: true),
      SaveOutcome.unsupported,
    );
    expect(
      await store.save(game('6'), const Trailer(url: 'https://cdn/gone.mp4'), hd: true),
      SaveOutcome.failed,
    );
    expect(store.count, 0);
  });

  test('formatBytes', () {
    expect(formatBytes(845 * 1000 * 1000), '845 MB');
    expect(formatBytes(1800 * 1000 * 1000), '1.8 GB');
  });
}
