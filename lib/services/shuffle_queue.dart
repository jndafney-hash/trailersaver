import 'dart:math';

/// A shuffle bag: every item plays once, in random order, before any item
/// repeats. Items can be added while it is in use (they join the current
/// round at a random spot) and removed (e.g. when their video won't play).
class ShuffleQueue<T> {
  final Random _random;
  final List<T> _all = [];
  final List<T> _bag = [];
  T? _last;

  ShuffleQueue({Random? random}) : _random = random ?? Random();

  int get length => _all.length;
  bool get isEmpty => _all.isEmpty;

  /// Whether any item (this round or not) passes [test].
  bool any(bool Function(T) test) => _all.any(test);

  void add(T item) {
    if (_all.contains(item)) return;
    _all.add(item);
    _bag.insert(_random.nextInt(_bag.length + 1), item);
  }

  void addAll(Iterable<T> items) => items.forEach(add);

  void remove(T item) {
    _all.remove(item);
    _bag.remove(item);
  }

  /// The next item this round that passes [test], or null if none is left
  /// this round (the round isn't restarted for it).
  T? nextWhere(bool Function(T) test) {
    if (_bag.isEmpty && _all.isNotEmpty) {
      _bag
        ..addAll(_all)
        ..shuffle(_random);
    }
    for (var i = _bag.length - 1; i >= 0; i--) {
      if (test(_bag[i])) return _last = _bag.removeAt(i);
    }
    return null;
  }

  /// Like [nextWhere], but if nothing left this round passes [test] while
  /// something in the queue does, a new round starts for it.
  T? nextWhereAnyRound(bool Function(T) test) {
    final hit = nextWhere(test);
    if (hit != null || !_all.any(test)) return hit;
    _bag
      ..clear()
      ..addAll(_all)
      ..shuffle(_random);
    return nextWhere(test);
  }

  /// The next item, or null when the queue is empty.
  T? next() {
    if (_all.isEmpty) return null;
    if (_bag.isEmpty) {
      _bag
        ..addAll(_all)
        ..shuffle(_random);
      // Don't play the same thing twice in a row across rounds.
      if (_bag.length > 1 && _bag.last == _last) {
        _bag.insert(0, _bag.removeLast());
      }
    }
    return _last = _bag.removeLast();
  }
}
