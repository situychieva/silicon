/// Releases concurrent vision results in capture order.
///
/// Frames are submitted with increasing sequence numbers and complete in any
/// order. A result is released only once every earlier frame has completed,
/// so the rules always see frames in the order they were captured. A failed
/// request completes with `null` and is released as a failure, never as empty
/// hands.
class FrameSequencer<T> {
  FrameSequencer({this.maxInFlight = 4});

  /// Bound on outstanding requests. Skip sampling a frame when full.
  final int maxInFlight;

  final _inFlight = <int>{};
  final _done = <int, T?>{};
  int? _next;
  int? _lastSubmitted;
  int _generation = 0;

  int get inFlight => _inFlight.length;
  bool get canSubmit => _inFlight.length < maxInFlight;

  /// Increments on [reset]. Tag requests with it and drop results from an
  /// older generation.
  int get generation => _generation;

  void submitted(int seq) {
    if (_lastSubmitted != null && seq <= _lastSubmitted!) {
      throw ArgumentError.value(seq, 'seq', 'must increase');
    }
    _lastSubmitted = seq;
    _next ??= seq;
    _inFlight.add(seq);
  }

  /// Records a result ([result] null for a failure) and returns every result
  /// that can now be applied, oldest first. Unknown or stale sequence numbers
  /// are ignored.
  List<(int seq, T? result)> completed(int seq, T? result, {int? generation}) {
    if (generation != null && generation != _generation) return const [];
    if (!_inFlight.remove(seq)) return const [];
    _done[seq] = result;
    final ready = <(int, T?)>[];
    while (_next != null) {
      final next = _next!;
      if (_done.containsKey(next)) {
        ready.add((next, _done.remove(next)));
        _next = _nextAfter(next);
      } else if (_inFlight.contains(next)) {
        break;
      } else {
        _next = _nextAfter(next);
      }
    }
    return ready;
  }

  int? _nextAfter(int seq) {
    final candidates = [..._inFlight, ..._done.keys].where((s) => s > seq);
    if (candidates.isEmpty) return null;
    return candidates.reduce((a, b) => a < b ? a : b);
  }

  /// Drops everything in flight, e.g. after an interruption or a new order.
  /// Late results for the old frames are ignored.
  void reset() {
    _inFlight.clear();
    _done.clear();
    _next = null;
    _generation++;
    // Keep _lastSubmitted: capture numbering continues across resets.
  }
}
