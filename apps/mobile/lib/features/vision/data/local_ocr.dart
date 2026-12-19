import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

const _channel = MethodChannel('packcheck/text_ocr');

enum OcrFailure implements Exception { timeout, unavailable }

/// Only the JPEG crosses the platform channel. The catalog stays in Dart.
/// A menu draft or label hint may use individual legible rows. A receipt
/// requires every row to be legible to avoid dropping an ordered item.
Future<List<String>> readTextRows(
  Uint8List jpeg, {
  bool requireComplete = false,
}) async {
  try {
    final result = await _channel
        .invokeListMethod<Map<Object?, Object?>>('recognize', jpeg)
        .timeout(const Duration(seconds: 15));
    final boxes = result!.map(_TextBox.new).toList();
    if (requireComplete && boxes.any((box) => !box.readable)) return [];
    return _rows(boxes);
  } on TimeoutException {
    throw OcrFailure.timeout;
  } catch (_) {
    // Keep platform errors and recognized text out of the UI and logs.
    throw OcrFailure.unavailable;
  }
}

class _TextBox {
  _TextBox(Map<Object?, Object?> box)
    : text = (box['text'] as String).trim(),
      confidence = box['confidence'] as double,
      left = box['left'] as double,
      top = box['top'] as double,
      right = box['right'] as double,
      bottom = box['bottom'] as double;

  final String text;
  final double confidence, left, top, right, bottom;
  double get center => (top + bottom) / 2;
  double get height => bottom - top;

  bool get readable =>
      text.isNotEmpty &&
      confidence >= .6 &&
      0 < left &&
      left < right &&
      right < 1 &&
      0 < top &&
      top < bottom &&
      bottom < 1;
}

/// OCR can report the quantity column separately, even after all the names.
/// Join fragments with overlapping baselines before parsing item lines.
List<String> _rows(List<_TextBox> boxes) {
  boxes.sort((a, b) => a.center.compareTo(b.center));
  final rows = <List<_TextBox>>[];
  for (final box in boxes) {
    final first = rows.lastOrNull?.first;
    if (first == null ||
        box.center - first.center > math.min(box.height, first.height) * .5) {
      rows.add([]);
    }
    rows.last.add(box);
  }
  return [
    for (final row in rows)
      if (row.every((box) => box.readable))
        (row..sort((a, b) => a.left.compareTo(b.left)))
            .map((box) => box.text)
            .join(' '),
  ];
}
