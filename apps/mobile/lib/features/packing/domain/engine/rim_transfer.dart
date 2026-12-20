import 'dart:math';
import 'dart:typed_data';

import '../bag_frame.dart';

enum Motion { idle, held, approaching, crossing, inside, uncertain }

/// The label can disappear as a package goes behind the fold.
/// Follow the appearance of the matched crop and of the touching hand in
/// the source image. Never predict a deposit across a missing image.
class RimTransfer {
  RimTransfer._(this.crop, this._span, this._front, this._lastBag);
  final Box crop;
  final Box _span;
  final _palette = Uint8List(4096);
  int _front;
  (int, int, int)? _hand;
  int _largest = 0, _above = 0, _reach = 0, _previous = 0;
  int _shrinking = 0, _contact = 0;
  DateTime? _clearedAt;
  _Surface? _retained;
  double _startDistance = 0;
  bool _retreat = false;
  Motion phase = Motion.idle;

  static RimTransfer? start(BagFrame frame, Box crop) {
    if (!frame.visible || frame.hands.length > 1) return null;
    final rim = frame.rim!;
    final w = rim.span.width;
    if (crop.width < .25 * w ||
        crop.height < .25 * w ||
        crop.width > .8 * w ||
        crop.top >= rim.at(crop.left + crop.width ~/ 2) ||
        !rim.span.containsRectangle(crop)) {
      return null;
    }
    final track = RimTransfer._(crop, rim.span, rim.front, frame.at);
    var samples = 0;
    for (var x = crop.left; x < crop.right; x++) {
      for (var y = crop.top; y < min(crop.bottom, rim.at(x)); y++) {
        final p = rim.pixel(x, y);
        final r = rim.rgb[p], g = rim.rgb[p + 1], b = rim.rgb[p + 2];
        if (!_distinct(r, g, b)) continue;
        samples++;
        // Coarse RGB bins with a one-bin margin for lighting changes.
        for (var i = max(0, r ~/ 16 - 1); i <= min(15, r ~/ 16 + 1); i++) {
          for (var j = max(0, g ~/ 16 - 1); j <= min(15, g ~/ 16 + 1); j++) {
            track._palette.fillRange(
              i * 256 + j * 16 + max(0, b ~/ 16 - 1),
              i * 256 + j * 16 + min(16, b ~/ 16 + 2),
              1,
            );
          }
        }
      }
    }
    if (samples < .18 * crop.width * crop.height) return null;
    final first = track._measure(rim);
    if (first.area < .075 * w * w || first.above < .03 * w * w) return null;
    track._largest = track._previous = first.area;
    track._above = first.above;
    track._startDistance = first.distance;
    return track;
  }

  // Ignore plain kraft paper, white highlights and neutral midtones.
  static bool _distinct(int r, int g, int b) {
    final hi = max(r, max(g, b));
    return hi < 95 || hi - min(r, min(g, b)) > 93;
  }

  bool _matches(RimView rim, int x, int y) {
    final p = rim.pixel(x, y), rgb = rim.rgb;
    final r = rgb[p], g = rgb[p + 1], b = rgb[p + 2];
    return _distinct(r, g, b) &&
        _palette[(r ~/ 16) * 256 + (g ~/ 16) * 16 + b ~/ 16] != 0;
  }

  // Estimate chroma from an adjacent segmented hand, including gloves.
  // This is learned anew for each grip. There is no skin color preset.
  (int, int, int)? _profile(RimView rim, Mask hand) {
    final box = hand.box;
    final bins = <int, (int, int, int, int)>{};
    var touching = 0;
    for (var x = box.left; x < box.right; x++) {
      for (var y = box.top; y < min(box.bottom, rim.at(x)); y++) {
        if (!hand.has(x, y)) continue;
        final p = rim.pixel(x, y);
        final g = rim.rgb[p + 1], a = rim.rgb[p] - g, b = g - rim.rgb[p + 2];
        final key = ((a + 255) ~/ 12) * 256 + ((b + 255) ~/ 12) * 4 + g ~/ 80;
        final (n, u, v, t) = bins[key] ?? (0, 0, 0, 0);
        bins[key] = (n + 1, u + a, v + b, t + g);
        if ((x - crop.left - crop.width ~/ 2).abs() > rim.span.width * .35) {
          continue;
        }
        if ((x + 2 < rim.span.right && _matches(rim, x + 2, y)) ||
            (x - 2 >= rim.span.left && _matches(rim, x - 2, y)) ||
            (y + 2 < rim.span.bottom && _matches(rim, x, y + 2))) {
          touching++;
        }
      }
    }
    if (touching < 4 || bins.isEmpty) return null;
    final (n, a, b, g) = bins.values.reduce((a, b) => a.$1 > b.$1 ? a : b);
    return n >= 20 ? (a ~/ n, b ~/ n, g ~/ n) : null;
  }

  _Surface _measure(RimView rim) {
    final mid = crop.left + crop.width ~/ 2, w = rim.span.width;
    var area = 0,
        above = 0,
        aligned = 0,
        reach = 0,
        low = 0,
        depth = 0,
        center = 0;
    final hand = _hand;
    for (
      var x = max(rim.span.left, mid - (w * .35).round());
      x < min(rim.span.right, mid + (w * .35).round());
      x++
    ) {
      final edge = rim.edges[x];
      final lip = edge == 0 ? rim.at(x) : edge;
      var atEdge = 0;
      for (
        var y = max(rim.span.top, lip - (w * .72).round());
        y < min(lip, rim.span.bottom);
        y++
      ) {
        final d = lip - y;
        if (hand != null && d <= .48 * w) {
          final p = rim.pixel(x, y), g = rim.rgb[p + 1];
          if ((rim.rgb[p] - g - hand.$1).abs() <= 10 &&
              (g - rim.rgb[p + 2] - hand.$2).abs() <= 10 &&
              (g - hand.$3).abs() < 80) {
            reach++;
            if (d <= .28 * w) low++;
          }
        }
        if ((x - mid).abs() > .31 * w || !_matches(rim, x, y)) continue;
        area++;
        depth += d;
        center += x;
        if (d > w / 3) above++;
        if (d <= .09 * w && edge != 0) atEdge++;
      }
      if (atEdge >= 2) aligned++;
    }
    return _Surface(
      area,
      above,
      aligned,
      reach,
      low,
      depth / max(area, 1),
      center / max(area, 1),
    );
  }

  // A partly covered bag may sustain a transfer while the actual fold
  // stays visible. A weak box alone can never start one.
  DateTime _lastBag;

  Motion advance(BagFrame frame) {
    if (frame.bagConfidence >= .18) _lastBag = frame.at;
    final rim = frame.rim;
    if (frame.at.difference(_lastBag) > maxFrameGap ||
        rim == null ||
        rim.span != _span ||
        (rim.front - _front).abs() > rim.span.width * .18 ||
        frame.hands.length > 1) {
      return phase = Motion.uncertain;
    }
    _front = rim.front;
    final w = rim.span.width;
    final hand = frame.hands.singleOrNull;
    if (hand != null) _hand ??= _profile(rim, hand);
    final s = _measure(rim);
    // Losing the visual track cannot be repaired by a later hand crossing.
    if (s.area < w * w * .005) return phase = Motion.uncertain;
    final clipped = s.aligned >= w * .08;
    _largest = max(_largest, s.area);
    _above = max(_above, s.above);
    _reach = max(_reach, s.reach);
    _startDistance = max(_startDistance, s.distance);
    if (_hand != null && s.reach >= w * w * .022) _contact++;
    if (_contact >= 2 && phase == Motion.idle) phase = Motion.held;
    if (_contact >= 2 &&
        clipped &&
        s.low > .02 * w * w &&
        phase == Motion.held) {
      phase = Motion.approaching;
    }
    if (_hand != null && clipped && s.area < _previous * .93) _shrinking++;
    if (phase != Motion.crossing && s.area > _previous * 1.25) _shrinking = 0;
    _previous = s.area;
    if (phase == Motion.approaching &&
        _shrinking >= 2 &&
        clipped &&
        s.area < _largest * .6 &&
        s.above < _above * .5 &&
        s.distance < _startDistance - .09 * w &&
        (s.x - crop.left - crop.width / 2).abs() < .2 * w) {
      phase = Motion.crossing;
    }
    if (phase == Motion.crossing) {
      if (s.above > _above * .72 || s.area > _largest * .85) {
        return phase = Motion.uncertain;
      }
      if (s.reach == _reach) _retreat = false;
      if (s.reach > _reach * .08 && s.reach < _reach * .85) _retreat = true;
      // A hand lifting the item out of the opening also recedes. Let the
      // view settle, then require a stable remnant at the fold without
      // the product growing back into the space above it.
      if (_retreat &&
          s.reach < _reach * .45 &&
          s.above < _above * .50 &&
          s.area < _largest * .7 &&
          clipped) {
        _clearedAt ??= frame.at;
        final last = _retained;
        if (last != null &&
            frame.at.difference(_clearedAt!) >=
                const Duration(milliseconds: 180) &&
            (s.area - last.area).abs() < _largest * .15 &&
            (s.x - last.x).abs() < w * .08 &&
            (s.distance - last.distance).abs() < w * .08) {
          phase = Motion.inside;
        }
        _retained = s;
      } else {
        _clearedAt = null;
        _retained = null;
      }
    }
    return phase;
  }
}

class _Surface {
  const _Surface(
    this.area,
    this.above,
    this.aligned,
    this.reach,
    this.low,
    this.distance,
    this.x,
  );
  final int area, above, aligned, reach, low;
  final double distance, x;
}
