import 'dart:math' as math;

/// Rolling numbers for a live run: analyzed frames, frames skipped because the
/// previous one was still running, and capture-to-shortlist latency.
class RunStats {
  RunStats({DateTime? startedAt}) : startedAt = startedAt ?? DateTime.now();

  final DateTime startedAt;
  final List<double> _latencies = [];
  int analyzed = 0;
  int dropped = 0;

  void addLatency(double ms) {
    analyzed++;
    _latencies.add(ms);
  }

  double? get medianMs => percentile(0.5);
  double? get p95Ms => percentile(0.95);

  /// Nearest-rank percentile of recorded latencies.
  double? percentile(double p) {
    if (_latencies.isEmpty) return null;
    final sorted = [..._latencies]..sort();
    final rank = (p * sorted.length).ceil().clamp(1, sorted.length);
    return sorted[rank - 1];
  }

  double analyzedPerSecond(DateTime now) {
    final seconds = now.difference(startedAt).inMilliseconds / 1000;
    return seconds <= 0 ? 0 : analyzed / math.max(seconds, 1e-3);
  }
}
