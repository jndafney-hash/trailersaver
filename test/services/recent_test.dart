import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/services/recent_store.dart';
import 'package:trailersaver/services/shuffle_queue.dart';

void main() {
  test('recent games: newest first, limited', () {
    final r = RecentStore.inMemory(['a', 'b', 'c']);
    expect(r.last(2), {'c', 'b'});
    expect(r.last(0), isEmpty);
  });

  test('nextWhereAnyRound starts a new round when this one has no match', () {
    final q = ShuffleQueue<int>(random: Random(1))..addAll([1, 2, 3, 4]);
    // Use up the even numbers this round.
    final firstEven = q.nextWhere((n) => n.isEven);
    final secondEven = q.nextWhere((n) => n.isEven);
    expect({firstEven, secondEven}, {2, 4});
    expect(q.nextWhere((n) => n.isEven), isNull);
    expect(q.nextWhereAnyRound((n) => n.isEven), isNotNull);
    expect(q.nextWhereAnyRound((n) => n > 10), isNull);
  });
}
