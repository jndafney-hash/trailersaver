import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/core/net/rate_limiter.dart';

import '../helpers.dart';

void main() {
  test('spaces calls by the interval and honours pause', () async {
    final clock = FakeClock();
    final sleeps = <Duration>[];
    final limiter = RateLimiter(
      const Duration(seconds: 1),
      now: clock.call,
      sleep: (d) async {
        sleeps.add(d);
        clock.advance(d);
      },
    );
    await Future.wait([for (var i = 0; i < 3; i++) limiter.run(() async => i)]);
    expect(sleeps, [const Duration(seconds: 1), const Duration(seconds: 1)]);

    limiter.pause(const Duration(seconds: 60));
    await limiter.run(() async {});
    expect(sleeps.last, const Duration(seconds: 60));
  });
}
