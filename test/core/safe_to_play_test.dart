import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/core/models/trailer.dart';

void main() {
  test('only secure web addresses and files on this device play', () {
    expect(
      Trailer.safeToPlay('https://video.akamai.steamstatic.com/store_trailers/1/hls.m3u8'),
      isTrue,
    );
    expect(Trailer.safeToPlay(r'C:\Users\me\AppData\Roaming\trailersaver\video.mp4'), isTrue);
    expect(Trailer.safeToPlay('C:/games/video.mp4'), isTrue);
    expect(
      Trailer.safeToPlay('/storage/emulated/0/ES-DE/downloaded_media/snes/videos/a.mp4'),
      isTrue,
    );

    expect(Trailer.safeToPlay('http://example.com/a.mp4'), isFalse);
    expect(Trailer.safeToPlay('av://lavfi:testsrc'), isFalse);
    expect(Trailer.safeToPlay('ytdl://something'), isFalse);
    expect(Trailer.safeToPlay('memory://data'), isFalse);
    expect(Trailer.safeToPlay('edl://a.mp4,0,10'), isFalse);
    expect(Trailer.safeToPlay('file:///etc/passwd'), isFalse);
    expect(Trailer.safeToPlay(''), isFalse);
  });
}
