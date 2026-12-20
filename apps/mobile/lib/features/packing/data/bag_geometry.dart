import 'dart:math';
import 'dart:typed_data';

import '../domain/bag_frame.dart';
import 'front_rim.dart';

/// YOLOE supplies a wide bag box and hand pixels. The front fold is
/// measured in the image itself, even when a hand obscures the bag box.
BagFrame decodeBag(
  DateTime at,
  Box viewport,
  Uint8List rgb,
  List<double> boxes,
  List<int> masks,
) {
  if (boxes.length != 16 * 6 || masks.length != 16 * maskPixels) {
    throw const FormatException('Unexpected bag model outputs');
  }
  final hands = <Mask>[];
  final bits = masks is Uint8List ? masks : Uint8List.fromList(masks);
  var bagConfidence = 0.0;
  for (var i = 0; i < 16; i++) {
    final start = i * 6;
    final score = boxes[start + 4];
    if (score < .18) continue;
    final label = boxes[start + 5];
    if (label == 0) {
      if ((boxes[start + 2] - boxes[start]) / 4 >= viewport.width * .8 &&
          (boxes[start + 3] - boxes[start + 1]) / 4 >= viewport.width * .5) {
        bagConfidence = max(bagConfidence, score);
      }
      continue;
    }
    if (label != 1) throw const FormatException('Unexpected bag model class');
    if (score < .20) continue;
    int edge(int n) => (boxes[start + n] / 4).round().clamp(0, maskSide);
    final bounds = Box.fromPoints(
      Point(edge(0), edge(1)),
      Point(edge(2), edge(3)),
    ).intersection(viewport);
    if (bounds == null) continue;
    final hand = Mask.crop(
      Uint8List.sublistView(bits, i * maskPixels, (i + 1) * maskPixels),
      bounds,
    );
    if (hand == null || hand.area < 24) continue;
    if (!hands.any((h) => hand.overlap(h) > .65 * min(hand.area, h.area))) {
      hands.add(hand);
    }
  }
  return BagFrame(
    at: at,
    viewport: viewport,
    bagConfidence: bagConfidence,
    rim: frontRim(rgb, viewport),
    hands: hands,
  );
}
