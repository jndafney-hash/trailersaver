import 'dart:async';

/// Spaces calls at least [interval] apart, in the order they were made.
/// One instance is shared by everything that calls the same API.
class RateLimiter {
  Duration interval;
  final Future<void> Function(Duration) _sleep;
  final DateTime Function() _now;
  DateTime? _next;
  Future<void> _tail = Future.value();

  RateLimiter(this.interval,
      {Future<void> Function(Duration)? sleep, DateTime Function()? now})
      : _sleep = sleep ?? Future.delayed,
        _now = now ?? DateTime.now;

  /// Runs [task] once its turn comes.
  Future<T> run<T>(Future<T> Function() task) {
    final turn = _tail.then((_) => _waitForSlot());
    _tail = turn.catchError((_) {});
    return turn.then((_) => task());
  }

  /// Holds back every queued call for at least [duration] (used after the
  /// server says we are going too fast).
  void pause(Duration duration) {
    final until = _now().add(duration);
    if (_next == null || until.isAfter(_next!)) _next = until;
  }

  Future<void> _waitForSlot() async {
    final now = _now();
    if (_next != null && _next!.isAfter(now)) {
      await _sleep(_next!.difference(now));
    }
    final base = _next != null && _next!.isAfter(now) ? _next! : now;
    _next = base.add(interval);
  }
}
