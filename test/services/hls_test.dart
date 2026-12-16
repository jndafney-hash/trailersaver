import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/services/hls.dart';

const master = '''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",DEFAULT=YES,URI="audio/en.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=854x480,CODECS="avc1.4d401f,mp4a.40.2",AUDIO="aud"
video/480.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,AUDIO="aud"
video/1080.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=12000000,RESOLUTION=3840x2160,AUDIO="aud"
video/2160.m3u8
''';

const media = '''#EXTM3U
#EXT-X-VERSION:7
#EXT-X-TARGETDURATION:4
#EXT-X-MAP:URI="init.mp4"
#EXTINF:4.0,
seg1.m4s?sig=abc
#EXTINF:4.0,
seg2.m4s
#EXT-X-ENDLIST
''';

void main() {
  test('parses variants and picks HD (≤1080p) or closest to 480p', () {
    final m = HlsMaster.parse(master);
    expect(HlsMaster.isMaster(master), isTrue);
    expect(m.variants, hasLength(3));
    expect(m.pick(hd: true)!.uri, 'video/1080.m3u8');
    expect(m.pick(hd: false)!.uri, 'video/480.m3u8');
    final audio = m.audioFor(m.pick(hd: true)!);
    expect(audio!.uri, 'audio/en.m3u8');
    expect(attributes(m.variants.first.infLine)['CODECS'], 'avc1.4d401f,mp4a.40.2');
  });

  test('media playlist is rewritten to local files', () {
    final base = Uri.parse('https://cdn.example/app/1/video/1080.m3u8');
    final local = localizeMediaPlaylist(media, base, 'v');
    expect(local.files.map((f) => f.$1.toString()), [
      'https://cdn.example/app/1/video/init.mp4',
      'https://cdn.example/app/1/video/seg1.m4s?sig=abc',
      'https://cdn.example/app/1/video/seg2.m4s',
    ]);
    expect(local.files.map((f) => f.$2), ['v0001.mp4', 'v0002.m4s', 'v0003.m4s']);
    expect(local.text, contains('#EXT-X-MAP:URI="v0001.mp4"'));
    expect(local.text, contains('\nv0002.m4s\n'));
    expect(local.text, isNot(contains('https://')));
  });

  test('encrypted and live playlists are refused', () {
    final base = Uri.parse('https://x/a.m3u8');
    expect(
      () => localizeMediaPlaylist('#EXTM3U\nseg.ts\n', base, 'v'),
      throwsA(isA<HlsUnsupported>()),
    );
    expect(
      () => localizeMediaPlaylist(
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="k"\nseg.ts\n#EXT-X-ENDLIST\n',
        base,
        'v',
      ),
      throwsA(isA<HlsUnsupported>()),
    );
  });

  test('local master points at video.m3u8 and audio.m3u8', () {
    final m = HlsMaster.parse(master);
    final v = m.pick(hd: true)!;
    final text = localMaster(v, m.audioFor(v));
    expect(text, contains('URI="audio.m3u8"'));
    expect(text.trim().split('\n').last, 'video.m3u8');
  });
}
