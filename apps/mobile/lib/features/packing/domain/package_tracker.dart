const _absence = Duration(milliseconds: 2500);

/// Debounce fleeting views of the same package, allowing brief blur.
class PackageTracker {
  static const freshness = Duration(milliseconds: 700);
  int? _candidate, _visible;
  DateTime? _lastHit, _lastVisible;
  int? get visible => _visible;

  void observe(int? id, DateTime at) {
    expire(at);
    if (id == null || (_lastHit != null && !at.isAfter(_lastHit!))) return;
    if (id == _visible ||
        (id == _candidate && at.difference(_lastHit!) < freshness)) {
      _visible = id;
      _lastVisible = at;
    }
    _candidate = id;
    _lastHit = at;
  }

  void expire(DateTime now) {
    if (_lastVisible != null && now.difference(_lastVisible!) >= _absence) {
      _visible = null;
      _lastVisible = null;
    }
  }
}

/// Only fresh observations of absence can release a counted line.
/// A timer tick or a stalled camera cannot unlock it.
class CountedUnits {
  final _lastSeen = <int, DateTime>{};

  void unlock(int lineId) => _lastSeen.remove(lineId);

  void lock(int lineId, DateTime at) => _lastSeen[lineId] = at;

  /// Record even a single hit to keep a held unit locked. Returns true if
  /// this line has already counted during the current appearance.
  bool observe(int? lineId, DateTime at) {
    _lastSeen.removeWhere(
      (id, seen) => id != lineId && at.difference(seen) >= _absence,
    );
    final seen = _lastSeen[lineId];
    if (lineId == null || seen == null) return false;
    if (at.isAfter(seen)) _lastSeen[lineId] = at;
    return true;
  }
}
