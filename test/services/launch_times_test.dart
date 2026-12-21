import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/services/launch_times.dart';

void main() {
  test('expected wait: own time, else typical, else fallback', () {
    final t = LaunchTimes.inMemory();
    expect(t.expected('a'), const Duration(seconds: 20));
    t
      ..note('a', const Duration(seconds: 30))
      ..note('b', const Duration(seconds: 10))
      ..note('c', const Duration(seconds: 12));
    expect(t.expected('a'), const Duration(seconds: 30));
    expect(t.knows('a'), isTrue);
    expect(t.expected('new'), const Duration(seconds: 12));
  });

  test('bar fills steadily, then creeps but never completes', () {
    const exp = Duration(seconds: 10);
    expect(LaunchTimes.progress(Duration.zero, exp), 0);
    expect(LaunchTimes.progress(const Duration(seconds: 5), exp), closeTo(0.45, 0.001));
    expect(LaunchTimes.progress(exp, exp), closeTo(0.9, 0.001));
    final later = LaunchTimes.progress(const Duration(seconds: 20), exp);
    final muchLater = LaunchTimes.progress(const Duration(minutes: 5), exp);
    expect(later, greaterThan(0.9));
    expect(muchLater, greaterThan(later));
    expect(muchLater, lessThan(1));
  });
}
