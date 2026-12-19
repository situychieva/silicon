import '../../packing/domain/engine/label_matching.dart';
import '../../packing/domain/engine/order.dart';
import '../../packing/domain/engine/receipt.dart';

final _order = RegExp(
  r'^(?:(?:order|buyurtma|заказ)\s*(?:n[oº°]\.?)?\s*:?\s*[#№-]?|[#№])\s*([a-z]*-?\d+[a-z0-9-]*)$',
  caseSensitive: false,
  unicode: true,
);
final _heading = RegExp(
  r'^(?:items? qty|qty items?)(?: price)?$',
  caseSensitive: false,
);
final _count = RegExp(
  r'^(?:(?:total )?items?\s*:?\s*(\d+)|(\d+) items?)$',
  caseSensitive: false,
);
final _footer = RegExp(
  r'^(?:(?:grand total|total|jami|итого)\s*:?\s*[$€£]?\s*\d[\d., ]*(?:uzs|sum|сум)?|thank you[!.]?|end)$',
  caseSensitive: false,
  unicode: true,
);
final _separator = RegExp(r'^[-–—=_. ]+$');
ReceiptRead _incomplete(String problem) => ReceiptRead(
  orderNumber: null,
  lines: const [],
  wholeReceiptVisible: false,
  problem: problem,
);

String _quote(String text) =>
    '"${text.length > 32 ? '${text.substring(0, 31)}…' : text}"';

typedef ReceiptRow = ({String text, String? problem});

ReceiptRead parseReceipt(List<String> rows, List<CatalogProduct> catalog) =>
    parseReceiptRows(rows.map((text) => (text: text, problem: null)), catalog);

ReceiptRead parseReceiptRows(
  Iterable<ReceiptRow> rows,
  List<CatalogProduct> catalog,
) {
  String? number;
  final body = <ReceiptRow>[];
  for (final row in rows) {
    final text = row.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (row.problem == null && _separator.hasMatch(text)) continue;
    final header = _order.firstMatch(text);
    if (header != null) {
      if (row.problem != null) return _incomplete(row.problem!);
      if (number != null) {
        return _incomplete(
          'Two order numbers in the photo. Scan one receipt at a time',
        );
      }
      number = header[1];
    } else if (number != null) {
      body.add((text: text, problem: row.problem));
    }
  }
  if (number == null) {
    return _incomplete(
      rows.isEmpty
          ? 'No text found. Put the receipt inside the frame, in good light and in focus'
          : 'No order number found. Print it as "Order #1042" and keep it in the frame',
    );
  }

  final table = body.indexWhere((row) => _dishHeading.hasMatch(row.text));
  if (table < 0) return _ticket(body, number, catalog);
  final problem = body[table].problem;
  if (problem != null) return _incomplete(problem);
  return _invoice(body.skip(table + 1), number, catalog);
}

// Russian delivery invoices put customer and dispatch details between the
// order number and the table. Vision can mix Latin and Cyrillic in "К-во".
final _dishHeading = RegExp(
  r'^наименование [кk](?:ол)?-[вb][оo] цена сумма$',
  caseSensitive: false,
  unicode: true,
);
final _dishCount = RegExp(
  r'^количество блюд\s*:?\s*(\d+)$',
  caseSensitive: false,
  unicode: true,
);
final _dishQuantity = RegExp(
  r'^(\d+)\s*(?:шт|порц)\.?\s*[xх×][\d ]*$',
  caseSensitive: false,
  unicode: true,
);

/// Each name has its own quantity row. The price columns can be absent for
/// free items. Only the printed dish count can close this table.
ReceiptRead _invoice(
  Iterable<ReceiptRow> rows,
  String number,
  List<CatalogProduct> catalog,
) {
  final products = {for (final p in catalog) p: productLabelKey(p.label)};
  final lines = <ReceiptLine>[];
  String? name;
  int? expected;
  for (final (:text, :problem) in rows) {
    if (expected == null && problem != null) return _incomplete(problem);
    final count = _dishCount.firstMatch(text);
    final quantity = _dishQuantity.firstMatch(text);
    if (_dishHeading.hasMatch(text)) {
      return _incomplete(
        'Two item tables in the photo. Scan one receipt at a time',
      );
    }
    if (expected != null) {
      // Totals, payment and comments are outside the counted table.
      if (count != null ||
          quantity != null ||
          _prefix.hasMatch(text) ||
          _suffix.hasMatch(text)) {
        return _incomplete(
          'Extra items or counts after the dish count. Scan one receipt at a time',
        );
      }
      continue;
    }
    if (name != null && quantity == null) {
      return _incomplete(
        'No quantity below ${_quote(name)}. Keep both lines in the frame',
      );
    }
    if (count != null) {
      expected = int.tryParse(count[1]!);
      if (expected == null) return _incomplete('Could not read the dish count');
    } else if (quantity != null) {
      if (name == null) {
        return _incomplete('Missing item name above ${_quote(text)}');
      }
      final value = int.tryParse(quantity[1]!);
      if (value == null || value <= 0) {
        return _incomplete('Unclear quantity for ${_quote(name)}');
      }
      lines.add(_match(name, value, products));
      name = null;
    } else {
      if (!_letter.hasMatch(text) || _unclear.hasMatch(text)) {
        return _incomplete(
          'Unclear item name ${_quote(text)}. Hold the phone steady',
        );
      }
      name = text;
    }
  }
  if (expected == null) {
    return _incomplete(
      'Missing dish count. Keep the "Количество блюд" line in the frame',
    );
  }
  return _finish(number, lines, expected);
}

/// Simple tickets start immediately after the order number. Require a footer
/// so a photo ending halfway down the list cannot start a smaller order.
ReceiptRead _ticket(
  List<ReceiptRow> rows,
  String number,
  List<CatalogProduct> catalog,
) {
  final items = <String>[];
  int? expected;
  var quantityColumn = false;
  var ended = false;
  for (final (:text, :problem) in rows) {
    if (problem != null) return _incomplete(problem);
    if (items.isEmpty && _heading.hasMatch(text)) {
      quantityColumn = true;
      continue;
    }

    final count = _count.firstMatch(text);
    if (count != null) {
      final value = int.tryParse((count[1] ?? count[2])!);
      if (value == null || (expected != null && value != expected)) {
        return _incomplete('The receipt prints two different item counts');
      }
      expected = value;
      ended = true;
    } else if (_footer.hasMatch(text)) {
      ended = true;
    } else {
      if (ended) {
        return _incomplete(
          'Unexpected text ${_quote(text)} after the end line. Keep only one '
          'receipt in the frame',
        );
      }
      items.add(text);
    }
  }
  if (!ended) {
    return _incomplete(
      'The end of the receipt is missing. Keep the last line ("Items: 5", '
      'a total, "Thank you" or "End") in the frame',
    );
  }
  final products = {for (final p in catalog) p: productLabelKey(p.label)};
  final lines = <ReceiptLine>[];
  for (final item in items) {
    final parsed = _item(item, allowBare: quantityColumn || expected != null);
    if (parsed == null) {
      return _incomplete(
        'No quantity on ${_quote(item)}. Print it as "2 x Name" or "Name x2"',
      );
    }
    lines.add(_match(parsed.name, parsed.quantity, products));
  }
  return _finish(number, lines, expected);
}

ReceiptRead _finish(String number, List<ReceiptLine> lines, int? expected) {
  if (lines.isEmpty) {
    return _incomplete('No items between the order number and the end line');
  }
  final units = lines.fold<int>(0, (sum, line) => sum + line.quantity!);
  if (expected != null && units != expected) {
    return _incomplete(
      'Read $units ${units == 1 ? 'item' : 'items'} but the receipt says '
      '$expected. A line may be blurry or outside the frame',
    );
  }
  return ReceiptRead(orderNumber: number, lines: lines);
}

// A bare number could be a price. Only accept it under a quantity heading
// or when a printed unit count independently confirms the quantities.
final _prefix = RegExp(r'^(\d+)\s*[xX×хХ]\s+(.+)$');
final _suffix = RegExp(r'^(.+?)\s+[xX×хХ]\s*(\d+)$');
final _bare = RegExp(r'^(?:(\d+) (.+)|(.+) (\d+))$');
final _price = RegExp(r'\s+[$€£]?\d+[.,]\d{2}$');
final _letter = RegExp(r'\p{L}', unicode: true);
final _unclear = RegExp(
  r'(^\d+ | \d+$|[?]|^[x×х]$|^(?:table|subtotal|tax|cash|change|discount|tip|total)\b)',
  caseSensitive: false,
  unicode: true,
);

({String name, int quantity})? _item(String text, {required bool allowBare}) {
  final label = text.replaceFirst(_price, '');
  final prefix = _prefix.firstMatch(label);
  final suffix = _suffix.firstMatch(label);
  final bare = allowBare ? _bare.firstMatch(label) : null;
  final name = prefix?[2] ?? suffix?[1] ?? bare?[2] ?? bare?[3];
  final quantity = int.tryParse(
    prefix?[1] ?? suffix?[2] ?? bare?[1] ?? bare?[4] ?? '',
  );
  if (quantity == null ||
      quantity <= 0 ||
      name == null ||
      !_letter.hasMatch(name) ||
      _unclear.hasMatch(name) ||
      (prefix != null && suffix != null)) {
    return null;
  }
  return (name: name, quantity: quantity);
}

ReceiptLine _match(
  String name,
  int quantity,
  Map<CatalogProduct, ({String words, String? size})> products,
) {
  final key = productLabelKey(name);
  CatalogProduct? match;
  var partial = false;
  var missingVariant = false;
  for (final MapEntry(key: product, value: candidate) in products.entries) {
    if (candidate == key) {
      if (match != null) {
        return ReceiptLine(
          printedName: name,
          quantity: quantity,
          match: ReceiptLineMatch.ambiguous,
        );
      }
      match = product;
    } else if ((key.size == null || key.size == candidate.size) &&
        ' ${candidate.words} '.contains(' ${key.words} ')) {
      partial = true;
      if (key.words == candidate.words ||
          productLabelKey(product.name) == key) {
        missingVariant = true;
      }
    }
  }
  if (match != null && !missingVariant) {
    return ReceiptLine(
      printedName: match.name,
      variant: match.variant,
      productId: match.id,
      quantity: quantity,
      match: ReceiptLineMatch.catalog,
    );
  }
  final size = productSize.firstMatch(name);
  return ReceiptLine(
    printedName: size == null
        ? name
        : name.replaceRange(size.start, size.end, '').trim(),
    variant: size?[0],
    quantity: quantity,
    match: partial ? ReceiptLineMatch.ambiguous : ReceiptLineMatch.offCatalog,
  );
}
