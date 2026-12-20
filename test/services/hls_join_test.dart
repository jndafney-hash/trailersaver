import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/services/offline_store.dart';

void main() {
  test('pieces of a playlist, init first, each once', () {
    const playlist = '''#EXTM3U
#EXT-X-MAP:URI="v0001.mp4"
#EXTINF:4.0,
v0002.m4s
#EXT-X-BYTERANGE:100@0
#EXTINF:4.0,
v0003.m4s
#EXTINF:4.0,
v0003.m4s
#EXT-X-ENDLIST
''';
    expect(OfflineStore.localPieces(playlist), ['v0001.mp4', 'v0002.m4s', 'v0003.m4s']);
  });

  test('saved HLS pieces join into one video and one sound file', () async {
    final dir = Directory.systemTemp.createTempSync('join_test');
    void write(String name, String text) => File('${dir.path}/$name').writeAsStringSync(text);
    write(
      'video.m3u8',
      '#EXTM3U\n#EXT-X-MAP:URI="v1.mp4"\n#EXTINF:1,\nv2.m4s\n#EXTINF:1,\nv3.m4s\n',
    );
    write('audio.m3u8', '#EXTM3U\n#EXTINF:1,\na1.ts\n#EXTINF:1,\na2.ts\n');
    write('v1.mp4', 'I');
    write('v2.m4s', 'A');
    write('v3.m4s', 'B');
    write('a1.ts', 'x');
    write('a2.ts', 'y');

    final joined = await OfflineStore.joinHlsPieces(dir);
    expect(joined, ('video.mp4', 'audio.ts', 5));
    expect(File('${dir.path}/video.mp4').readAsStringSync(), 'IAB');
    expect(File('${dir.path}/audio.ts').readAsStringSync(), 'xy');
  });
}
