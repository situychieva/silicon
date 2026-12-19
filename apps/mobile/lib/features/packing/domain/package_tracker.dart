/// Debounce fleeting views of the same package. A suggestion stays readable
/// through the drop, without turning disappearance into a packed unit.
class PackageTracker {
  int? _candidate, _visible;
  DateTime? _lastHit, _lastVisible;
  int? get visible => _visible;

  void observe(int? id, DateTime at) {
    expire(at);
    if (id == null || (_lastHit != null && !at.isAfter(_lastHit!))) return;
    if (id == _visible ||
        (id == _candidate &&
            at.difference(_lastHit!) < const Duration(milliseconds: 700))) {
      _visible = id;
      _lastVisible = at;
    }
    _candidate = id;
    _lastHit = at;
  }

  void expire(DateTime now) {
    if (_lastVisible != null &&
        now.difference(_lastVisible!) >= const Duration(milliseconds: 2500)) {
      _visible = null;
      _lastVisible = null;
    }
  }
}
