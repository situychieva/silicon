import '../../packing/domain/engine/label_matching.dart';
import '../../packing/domain/engine/order.dart';
import '../../packing/domain/engine/receipt.dart';
import 'ocr_row.dart';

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

// Vision can mix Latin, Cyrillic and zero in "К-во" on delivery invoices.
final _dishHeading = RegExp(
  r'^наименование [кk](?:ол)?-[вb][оo0] цена сумма$',
  caseSensitive: false,
  unicode: true,
);
final _dishCount = RegExp(
  r'^количество блюд\s*:?\s*(\d+)$',
  caseSensitive: false,
  unicode: true,
);
final dishQuantity = RegExp(
  r'^(\d+)\s*(?:шт|порц)\.?\s*[xх×][\d ]*$',
  caseSensitive: false,
  unicode: true,
);

ReceiptRead parseReceipt(List<String> rows, List<CatalogProduct> catalog) =>
    parseReceiptRows(rows.map((text) => (text: text, problem: null)), catalog);

/// A crop of the item list is enough. Headings and totals can identify the
/// table and its quantity column, but the printed count can include skipped rows.
ReceiptRead parseReceiptRows(
  Iterable<OcrRow> rows,
  List<CatalogProduct> catalog,
) {
  final body = <String?>[];
  var quantityColumn = false;
  int? printedCount;
  int? dishCount;
  var skippedItems = false;
  for (final row in rows) {
    final text = row.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (row.problem != null) {
      // Keep the gap so a quantity cannot jump to a different item.
      if (_looksLikeItem(text, quantityColumn)) skippedItems = true;
      body.add(null);
      continue;
    }
    final isQuantityHeading = _heading.hasMatch(text);
    if (isQuantityHeading || _dishHeading.hasMatch(text)) {
      // Ignore customer and dispatch details above the table.
      body.clear();
      skippedItems = false;
      quantityColumn = isQuantityHeading;
      continue;
    }
    final count = _count.firstMatch(text);
    if (count != null) {
      printedCount = int.tryParse((count[1] ?? count[2])!);
      break;
    }
    final dishes = _dishCount.firstMatch(text);
    if (dishes != null) {
      // An invoice total is for comparison only. It must not turn bare
      // numbers (e.g. prices) into quantities in the two-row format.
      dishCount = int.tryParse(dishes[1]!);
      break;
    }
    if (_footer.hasMatch(text)) break;
    body.add(text);
  }

  final products = {for (final p in catalog) p: productLabelKey(p.label)};
  final lines = <ReceiptLine>[];
  String? pendingName;
  // Only treat an unidentified gap as a skipped item if there are products
  // on both sides. Blurry headers and footers are common.
  int? firstGap;
  for (final text in body) {
    // Only the immediately preceding row can supply an invoice item name.
    final name = pendingName;
    pendingName = null;
    if (text == null) {
      if (lines.isNotEmpty) firstGap ??= lines.length;
      continue;
    }
    if (_separator.hasMatch(text)) continue;
    final quantity = dishQuantity.firstMatch(text);
    if (quantity != null) {
      final value = int.tryParse(quantity[1]!);
      if (name != null && value != null && value > 0) {
        lines.add(_match(name, value, products));
      } else {
        skippedItems = true;
      }
      continue;
    }
    final item = _item(text, quantityColumn, printedCount);
    if (item != null) {
      lines.add(_match(item.name, item.quantity, products));
    } else {
      if (_looksLikeItem(text, quantityColumn)) skippedItems = true;
      if (_validName(text)) pendingName = text;
    }
  }
  if (lines.isEmpty) {
    return ReceiptRead(
      lines: const [],
      wholeReceiptVisible: false,
      problem: rows.isEmpty
          ? 'No text found. Put the item list inside the frame, in good light and in focus'
          : 'No readable items found. Frame the item names and quantities',
    );
  }
  return ReceiptRead(
    lines: lines,
    printedUnits: printedCount ?? dishCount,
    skippedItems: skippedItems || (firstGap != null && firstGap < lines.length),
  );
}

// An unreadable product or quantity can be evidence of a gap even without
// a printed total. Do not count arbitrary headings or footers as products.
final _quantityMarker = RegExp(
  r'^(?:\d+|\?)\s*[xX×хХ](?:\s|$)|\s[xX×хХ]\s*(?:\d+|\?)$',
);

/// The scanned receipt may still be in front of the camera when packing
/// starts. In particular, invoices can print an exact name above a quantity.
bool containsReceiptDetails(List<String> rows) => rows.any(
  (row) =>
      _looksLikeItem(row, false) ||
      _heading.hasMatch(row) ||
      _dishHeading.hasMatch(row) ||
      _count.hasMatch(row) ||
      _dishCount.hasMatch(row) ||
      _footer.hasMatch(row),
);

bool _looksLikeItem(String text, bool quantityColumn) =>
    _quantityMarker.hasMatch(text) ||
    dishQuantity.hasMatch(text) ||
    (quantityColumn &&
        _bare.hasMatch(text) &&
        !_count.hasMatch(text) &&
        !_footer.hasMatch(text));

final _prefix = RegExp(r'^(\d+)\s*[xX×хХ]\s+(.+)$');
final _suffix = RegExp(r'^(.+?)\s+[xX×хХ]\s*(\d+)$');
final _bare = RegExp(r'^(?:(\d+) (.+)|(.+) (\d+))$');
final _price = RegExp(r'\s+[$€£]?\d+[.,]\d{2}$');
final _letter = RegExp(r'\p{L}', unicode: true);
final _unclear = RegExp(
  r'(^\d+ | \d+$|[?]|^[x×х]$|^[#№]|^(?:order|buyurtma|заказ|table|subtotal|tax|cash|change|discount|tip|total)(?!\p{L}))',
  caseSensitive: false,
  unicode: true,
);

bool _validName(String name) =>
    _letter.hasMatch(name) && !_unclear.hasMatch(name);

({String name, int quantity})? _item(
  String text,
  bool quantityColumn,
  int? printedCount,
) {
  final label = text.replaceFirst(_price, '');
  final prefix = _prefix.firstMatch(label);
  final suffix = _suffix.firstMatch(label);
  final bare = prefix == null && suffix == null
      ? _bare.firstMatch(label)
      : null;
  final name = prefix?[2] ?? suffix?[1] ?? bare?[2] ?? bare?[3];
  final quantity = int.tryParse(
    prefix?[1] ?? suffix?[2] ?? bare?[1] ?? bare?[4] ?? '',
  );
  if (quantity == null ||
      quantity <= 0 ||
      name == null ||
      !_validName(name) ||
      (prefix != null && suffix != null)) {
    return null;
  }
  // Without a quantity heading a bare number might be a price. A printed
  // item count can bound it even when some other items were skipped.
  if (bare != null &&
      !quantityColumn &&
      (printedCount == null || quantity > printedCount)) {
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
