import 'dart:math';
import 'dart:typed_data';

/// Every mask is in the same upright, letterboxed prototype grid.
const maskSide = 160;
const maskPixels = maskSide * maskSide;
const maxFrameGap = Duration(milliseconds: 650);
typedef Box = Rectangle<int>;

/// Fractional coordinates in an upright camera image, before letterboxing.
typedef ImageRegion = ({double left, double top, double right, double bottom});

/// Require at least a quarter of each recognition crop in common.
bool overlaps(ImageRegion a, ImageRegion b) {
  double area(ImageRegion r) => (r.right - r.left) * (r.bottom - r.top);
  final width = min(a.right, b.right) - max(a.left, b.left);
  final height = min(a.bottom, b.bottom) - max(a.top, b.top);
  return width > 0 &&
      height > 0 &&
      width * height >= .25 * max(area(a), area(b));
}

class Mask {
  Mask._(this.bits, this.box, this.area);
  final Uint8List bits;
  final Box box;
  final int area;

  static Mask? crop(Uint8List pixels, Box bounds) {
    var left = bounds.right, right = bounds.left;
    var top = bounds.bottom, bottom = bounds.top, count = 0;
    final bits = Uint8List(maskPixels);
    for (var y = bounds.top; y < bounds.bottom; y++) {
      for (var x = bounds.left; x < bounds.right; x++) {
        final i = y * maskSide + x;
        if (pixels[i] == 0) continue;
        bits[i] = 1;
        count++;
        left = min(left, x);
        top = min(top, y);
        right = max(right, x + 1);
        bottom = y + 1;
      }
    }
    if (count == 0) return null;
    return Mask._(bits, Box(left, top, right - left, bottom - top), count);
  }

  bool has(int x, int y) =>
      x >= box.left &&
      x < box.right &&
      y >= box.top &&
      y < box.bottom &&
      bits[y * maskSide + x] != 0;

  int overlap(Mask other) {
    final common = box.intersection(other.box);
    if (common == null) return 0;
    var count = 0;
    for (var y = common.top; y < common.bottom; y++) {
      for (var x = common.left; x < common.right; x++) {
        final i = y * maskSide + x;
        count += bits[i] & other.bits[i];
      }
    }
    return count;
  }
}

/// A contrasting front fold measured in this image. Missing columns are
/// deliberately left blank. A fitted slope alone cannot prove occlusion.
class RimView {
  RimView(this.span, this.front, this.slope, this.edges, this.rgb);

  final Box span;
  final int front, slope;
  final Uint8List edges;
  final Uint8List rgb;
  int at(int x) =>
      front + ((x - span.left - span.width ~/ 2) * slope / 16).round();
  int pixel(int x, int y) => (y * maskSide + x) * 3;
}

class BagFrame {
  const BagFrame({
    required this.at,
    this.viewport = const Box(0, 0, maskSide, maskSide),
    this.bagConfidence = 0,
    this.rim,
    this.hands = const [],
  });
  final DateTime at;
  final Box viewport;
  final double bagConfidence;
  final RimView? rim;
  final List<Mask> hands;

  bool get visible => bagConfidence >= .30 && rim != null;

  Box regionBox(ImageRegion r) {
    final x = viewport.left + (viewport.width * (r.left + r.right) / 2).floor();
    final y = viewport.top + (viewport.height * (r.top + r.bottom) / 2).floor();
    final w = max(1, (viewport.width * (r.right - r.left)).round());
    final h = max(1, (viewport.height * (r.bottom - r.top)).round());
    // An OCR row is only a strip across the package. Include the pixels
    // around the text so the transfer can follow the packaging itself.
    if (h < viewport.width * .25 && w >= viewport.width * .15) {
      final side = max(w, (viewport.width * .4).round());
      return Box(x - side ~/ 2, y - side ~/ 2, side, side);
    }
    return Box(x - w ~/ 2, y - h ~/ 2, w, h);
  }
}
