import 'dart:typed_data';

import 'package:packcheck/features/packing/data/bag_geometry.dart';
import 'package:packcheck/features/packing/domain/bag_frame.dart';

const viewport = Box(30, 5, 100, 150);
const packageRegion = (left: .3, top: .28, right: .68, bottom: .54);
const held = Box(60, 47, 38, 48);
const grip = Box(45, 43, 15, 45);
const behind = Box(60, 89, 38, 21);
const lowered = Box(45, 64, 15, 45);
const withdrawn = Box(45, 37, 15, 38);

/// Paint a parcel and a glove on a folded paper background. Only the
/// bag box and glove masks reach the decoder, never parcel coordinates.
BagFrame capture(
  DateTime at, {
  Box? parcel = held,
  Box? glove = grip,
  bool lip = true,
  bool segment = true,
  double bagScore = .9,
  List<Box> otherHands = const [],
  int dx = 0,
  int dy = 0,
}) {
  const side = 640;
  final rgb = Uint8List(3 * side * side);
  void paint(Box rect, int r, int g, int b) {
    for (var x = rect.left; x < rect.right; x++) {
      for (var y = rect.top; y < rect.bottom; y++) {
        final p = (y * 4 + 2) * side + x * 4 + 2;
        rgb[p] = r;
        rgb[p + side * side] = g;
        rgb[p + 2 * side * side] = b;
      }
    }
  }

  Box move(Box b) => Box(b.left + dx, b.top + dy, b.width, b.height);
  paint(viewport, 176, 161, 143);
  if (parcel != null) paint(move(parcel), 35, 60, 195);
  if (glove != null) paint(move(glove), 126, 150, 120);
  if (lip) paint(Box(30, 110 + dy, 100, 4), 245, 245, 240);
  paint(Box(30, 114 + dy, 100, 41 - dy), 190, 95, 33);

  final boxes = Float32List(16 * 6)
    ..setAll(0, [120, 80, 520, 600, bagScore, 0]);
  final masks = Uint8List(16 * maskPixels);
  final hands = [if (glove != null && segment) move(glove), ...otherHands];
  for (final (index, h) in hands.indexed) {
    boxes.setAll((index + 1) * 6, [
      h.left * 4.0,
      h.top * 4.0,
      h.right * 4.0,
      h.bottom * 4.0,
      .9,
      1,
    ]);
    for (int y = h.top; y < h.bottom; y++) {
      final i = (index + 1) * maskPixels + y * maskSide;
      masks.fillRange(i + h.left, i + h.right, 1);
    }
  }
  return decodeBag(at, viewport, rgb, boxes, masks);
}

enum Pose {
  held,
  gripped,
  near,
  rim,
  crossing,
  released,
  settled,
  beside,
  empty,
  blocked,
  lifted,
}

BagFrame scene(DateTime at, Pose pose, {int dx = 0, int dy = 0}) {
  if (pose == Pose.blocked) return BagFrame(at: at);
  final (parcel, glove) = switch (pose) {
    Pose.held || Pose.gripped || Pose.lifted => (held, grip),
    Pose.near => (const Box(60, 70, 38, 40), lowered),
    Pose.rim => (const Box(60, 78, 38, 32), lowered),
    Pose.crossing => (behind, lowered),
    Pose.released => (behind, withdrawn),
    Pose.settled => (behind, null),
    Pose.beside => (const Box(31, 40, 18, 20), null),
    _ => (null, null),
  };
  return capture(at, parcel: parcel, glove: glove, dx: dx, dy: dy);
}

const entry = [
  Pose.gripped,
  Pose.near,
  Pose.rim,
  Pose.crossing,
  Pose.released,
  Pose.settled,
  Pose.settled,
];
