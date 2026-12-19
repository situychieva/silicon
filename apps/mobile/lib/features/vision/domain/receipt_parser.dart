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
const _incomplete = ReceiptRead(
  orderNumber: null,
  lines: [],
  wholeReceiptVisible: false,
);

typedef _Item = ({String name, int quantity});

/// A null row contains a clipped or low-confidence OCR fragment. Never drop
/// one from the item list, even when the other quantities add up.
ReceiptRead parseReceipt(List<String?> rows, List<CatalogProduct> catalog) {
  String? number;
  final body = <String?>[];
  for (final row in rows) {
    final text = row?.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (text != null && _separator.hasMatch(text)) continue;
    final header = _order.firstMatch(text ?? '');
    if (header != null) {
      if (number != null) return _incomplete;
      number = header[1];
    } else if (number != null) {
      body.add(text);
    }
  }
  if (number == null) return _incomplete;

  final table = body.indexWhere((row) => _dishHeading.hasMatch(row ?? ''));
  final items = table < 0
      ? _ticketItems(body)
      : _invoiceItems(body.skip(table + 1));
  if (items == null || items.isEmpty) return _incomplete;

  final products = {for (final p in catalog) p: productLabelKey(p.label)};
  return ReceiptRead(
    orderNumber: number,
    lines: [
      for (final item in items) _match(item.name, item.quantity, products),
    ],
  );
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
List<_Item>? _invoiceItems(Iterable<String?> rows) {
  final items = <_Item>[];
  String? name;
  var units = 0;
  var ended = false;
  for (final text in rows) {
    // Totals, payment and comments are outside the counted table.
    if (ended && text == null) continue;
    if (text == null || _dishHeading.hasMatch(text)) return null;
    final count = _dishCount.firstMatch(text);
    final quantity = _dishQuantity.firstMatch(text);
    if (ended) {
      if (count != null ||
          quantity != null ||
          _prefix.hasMatch(text) ||
          _suffix.hasMatch(text)) {
        return null;
      }
      continue;
    }
    if (count != null) {
      if (name != null || int.tryParse(count[1]!) != units) return null;
      ended = true;
    } else if (quantity != null) {
      final value = int.tryParse(quantity[1]!);
      if (name == null || value == null || value <= 0) return null;
      items.add((name: name, quantity: value));
      units += value;
      name = null;
    } else {
      if (name != null || !_letter.hasMatch(text) || _unclear.hasMatch(text)) {
        return null;
      }
      name = text;
    }
  }
  return ended ? items : null;
}

/// Simple tickets start immediately after the order number. Require a footer
/// so a photo ending halfway down the list cannot start a smaller order.
List<_Item>? _ticketItems(List<String?> rows) {
  final items = <String>[];
  int? expected;
  var quantityColumn = false;
  var ended = false;
  for (final text in rows) {
    if (text == null) return null;
    if (items.isEmpty && _heading.hasMatch(text)) {
      quantityColumn = true;
      continue;
    }

    final count = _count.firstMatch(text);
    if (count != null) {
      final value = int.tryParse((count[1] ?? count[2])!);
      if (value == null || (expected != null && value != expected)) {
        return null;
      }
      expected = value;
      ended = true;
    } else if (_footer.hasMatch(text)) {
      ended = true;
    } else {
      if (ended) return null;
      items.add(text);
    }
  }
  if (!ended) return null;

  final lines = <_Item>[];
  var units = 0;
  for (final item in items) {
    final parsed = _item(item, allowBare: quantityColumn || expected != null);
    if (parsed == null) return null;
    units += parsed.quantity;
    lines.add(parsed);
  }
  if (expected != null && units != expected) return null;
  return lines;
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

_Item? _item(String text, {required bool allowBare}) {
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
