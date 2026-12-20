import 'dart:math';
import 'dart:typed_data';

import '../domain/bag_frame.dart';

/// Look for a bright folded edge between the dark interior and the printed
/// face of a close paper bag. Use the source pixels because the bag
/// box alone does not tell us where the package should become occluded.
RimView? frontRim(Uint8List planar, Box span) {
  const side = maskSide * 4, plane = side * side;
  final rgb = Uint8List(maskPixels * 3);
  final points = <Point<int>>[];
  for (var x = span.left; x < span.right; x++) {
    var face = 100, next = 0;
    for (var y = span.bottom - 1; y >= span.top; y--) {
      final p = (y * 4 + 2) * side + x * 4 + 2;
      final i = (y * maskSide + x) * 3;
      final r = rgb[i] = planar[p];
      final g = rgb[i + 1] = planar[p + plane];
      final b = rgb[i + 2] = planar[p + 2 * plane];
      final lo = min(r, min(g, b)), hi = max(r, max(g, b));
      if (next >= 183 && next - lo > 30 && face <= 13) {
        points.add(Point(x, y + 1));
      }
      next = hi - lo < 50 ? lo : 0;
      face = lo < 166 && hi - lo > 65 ? 0 : face + 1;
    }
  }
  if (points.length < span.width * .4) return null;
  // Vote for the projected lip at the center, allowing two pixels of
  // curvature and sub-sampling noise around each slope.
  final mid = span.left + span.width ~/ 2;
  final votes = Int32List(maskSide + 6);
  var best = 0, front = 0, slope = 0;
  for (var k = -12; k <= 12; k++) {
    votes.fillRange(0, votes.length, 0);
    for (final p in points) {
      final v = p.y - ((p.x - mid) * k / 16).round();
      if (v >= span.top && v < span.bottom) votes[v + 3]++;
    }
    for (var i = span.top + span.width ~/ 3; i < span.bottom - 6; i++) {
      final score =
          votes[i] +
          2 * votes[i + 1] +
          3 * (votes[i + 2] + votes[i + 3] + votes[i + 4]) +
          2 * votes[i + 5] +
          votes[i + 6];
      if (score > best) {
        best = score;
        front = i;
        slope = k;
      }
    }
  }
  final edges = Uint8List(maskSide);
  final result = RimView(span, front, slope, edges, rgb);
  for (final p in points) {
    final predicted = result.at(p.x);
    if ((p.y - predicted).abs() <= 3 &&
        (edges[p.x] == 0 ||
            (p.y - predicted).abs() < (edges[p.x] - predicted).abs())) {
      edges[p.x] = p.y;
    }
  }
  final support = edges.indexed.where((v) => v.$2 != 0);
  return support.length >= span.width * .4 &&
          support.last.$1 - support.first.$1 >= span.width * .40
      ? result
      : null;
}
