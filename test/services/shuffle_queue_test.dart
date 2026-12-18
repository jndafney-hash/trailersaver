import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/services/shuffle_queue.dart';

void main() {
  test('plays every item once per round, no immediate repeats', () {
    final q = ShuffleQueue<int>(random: Random(1))..addAll(List.generate(10, (i) => i));
    int? previous;
    for (var round = 0; round < 20; round++) {
      final seen = <int>{};
      for (var i = 0; i < 10; i++) {
        final n = q.next()!;
        expect(n, isNot(previous));
        previous = n;
        seen.add(n);
      }
      expect(seen, hasLength(10));
    }
  });

  test('items added mid-round are played in that round; removed ones never', () {
    final q = ShuffleQueue<String>(random: Random(2))..addAll(['a', 'b', 'c']);
    q.next();
    q.add('d');
    q.remove('b');
    final rest = {q.next(), q.next(), q.next()};
    expect(rest.contains('d'), isTrue);
    expect(rest.contains('b'), isFalse);
  });

  test('empty queue returns null; single item repeats', () {
    final q = ShuffleQueue<int>();
    expect(q.next(), isNull);
    q.add(7);
    expect([q.next(), q.next()], [7, 7]);
  });

  test('nextWhere takes matching items first, once per round', () {
    final q = ShuffleQueue<int>(random: Random(1))..addAll([1, 2, 3, 4]);
    final evens = [q.nextWhere((n) => n.isEven), q.nextWhere((n) => n.isEven)];
    expect(evens..sort(), [2, 4]);
    expect(q.nextWhere((n) => n.isEven), isNull); // none left this round
    expect({q.next(), q.next()}, {1, 3});
  });
}
