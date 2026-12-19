import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../../packing/domain/engine/order.dart';
import '../../packing/domain/engine/receipt.dart';
import '../domain/receipt_parser.dart';
import '../domain/vision_client.dart';

const _channel = MethodChannel('packcheck/receipt_ocr');

/// Only the JPEG crosses the platform channel. The catalog stays in Dart.
Future<VisionResult<ReceiptRead>> readLocalReceipt({
  required Uint8List jpeg,
  required List<CatalogProduct> catalog,
}) async {
  final timer = Stopwatch()..start();
  try {
    final result = await _channel
        .invokeListMethod<Map<Object?, Object?>>('recognize', jpeg)
        .timeout(const Duration(seconds: 15));
    final boxes = result!.map(_TextBox.new).toList();
    final read = parseReceipt(_rows(boxes), catalog);
    return VisionResult(read, VisionUsage(elapsed: timer.elapsed));
  } on TimeoutException {
    throw const VisionFailure(VisionFailureKind.timeout);
  } catch (_) {
    // Don't propagate platform errors or raw text, or retry with a cloud API.
    throw const VisionFailure(VisionFailureKind.invalidOutput);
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
/// Join fragments with overlapping baselines. Keep uncertain rows in place
/// so the parser can distinguish unreadable items from unrelated text.
List<String?> _rows(List<_TextBox> boxes) {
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
      row.every((box) => box.readable)
          ? (row..sort((a, b) => a.left.compareTo(b.left)))
                .map((box) => box.text)
                .join(' ')
          : null,
  ];
}
