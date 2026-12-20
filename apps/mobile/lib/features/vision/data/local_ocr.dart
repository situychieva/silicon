import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../domain/ocr_row.dart';
import '../domain/receipt_parser.dart';

const _channel = MethodChannel('packcheck/text_ocr');

enum OcrFailure implements Exception { timeout, unavailable }

/// Menus and label hints can use the readable rows of a partial scan.
Future<List<String>> readTextRows(Uint8List jpeg) async => [
  for (final row in await recognizeText(jpeg))
    if (row.problem == null) row.text,
];

/// Only the JPEG crosses the platform channel. The catalog stays in Dart.
Future<List<OcrRow>> recognizeText(
  Uint8List jpeg, {
  bool receipt = false,
}) async => _rows(await _recognize(jpeg), receipt: receipt);

typedef LabelBox = ({
  String text,
  double left,
  double top,
  double right,
  double bottom,
});

/// Preserve row locations for associating label text with a camera instance.
Future<List<LabelBox>> readLabelBoxes(Uint8List jpeg) async {
  final result = <LabelBox>[];
  _rows(await _recognize(jpeg), receipt: false, located: result);
  return result;
}

Future<List<_TextBox>> _recognize(Uint8List jpeg) async {
  try {
    final result = await _channel
        .invokeListMethod<Map<Object?, Object?>>('recognize', jpeg)
        .timeout(const Duration(seconds: 15));
    return result!.map(_TextBox.new).toList();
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

  bool get clear => text.isNotEmpty && confidence >= .6;
  bool get inside =>
      0 < left &&
      left < right &&
      right < 1 &&
      0 < top &&
      top < bottom &&
      bottom < 1;
}

/// Why the recognized text can't be trusted, or null if every piece is clear.
String? _problem(List<_TextBox> boxes) {
  String quote(_TextBox box) => box.text.isEmpty
      ? ''
      : ' "${box.text.length > 24 ? '${box.text.substring(0, 23)}…' : box.text}"';
  final blurry = boxes.where((box) => !box.clear).toList();
  if (blurry.isNotEmpty) {
    return '${blurry.length == 1 ? 'Some text is' : '${blurry.length} pieces of text are'}'
        ' blurry${quote(blurry.first)}. Hold the phone steady with more light';
  }
  final edge = boxes.where((box) => !box.inside).firstOrNull;
  if (edge != null) {
    return 'Text${quote(edge)} touches the edge of the photo. Move the '
        'receipt fully inside the frame';
  }
  return null;
}

/// OCR can report the quantity column separately, even after all the names.
/// Keep each problem with its row so unrelated noise doesn't hide an
/// otherwise readable invoice or obscure the reason an item was rejected.
List<OcrRow> _rows(
  List<_TextBox> boxes, {
  required bool receipt,
  List<LabelBox>? located,
}) {
  boxes.sort((a, b) => a.center.compareTo(b.center));
  final rows = <List<_TextBox>>[];
  for (final box in boxes) {
    final first = rows.lastOrNull?.first;
    if (first == null ||
        box.center - first.center > math.min(box.height, first.height) * .5 ||
        // On a tilted two-line invoice the next name on the left may
        // overlap the quantity on the right. Prices still join to its right.
        (receipt &&
            box.left < first.left &&
            dishQuantity.hasMatch(first.text))) {
      rows.add([]);
    }
    rows.last.add(box);
  }
  return rows.map((row) {
    row.sort((a, b) => a.left.compareTo(b.left));
    final first = row.first;
    // Once the printed unit and multiplier are clear, separate digits
    // to their right are optional prices. Never relax confidence on the
    // name, quantity, total count or menu prices.
    if (receipt &&
        dishQuantity.hasMatch(first.text) &&
        row
            .skip(1)
            .every(
              (b) =>
                  b.inside &&
                  b.left >= first.right &&
                  RegExp(r'^[0-9 ]+$').hasMatch(b.text),
            )) {
      return (text: first.text, problem: _problem([first]));
    }
    final text = row.map((box) => box.text).join(' ');
    final problem = _problem(row);
    if (located != null && problem == null) {
      located.add((
        text: text,
        left: first.left,
        right: row.map((b) => b.right).reduce(math.max),
        top: row.map((b) => b.top).reduce(math.min),
        bottom: row.map((b) => b.bottom).reduce(math.max),
      ));
    }
    return (text: text, problem: problem);
  }).toList();
}
