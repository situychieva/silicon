import 'order.dart';

/// How the local parser matched one printed receipt line to the catalog.
enum ReceiptLineMatch {
  /// Exactly one catalog product and variant.
  catalog,

  /// Clearly printed, and clearly not in the catalog.
  offCatalog,

  /// More than one catalog product or variant could fit, e.g. "Cola" with
  /// two sizes.
  ambiguous,

  /// Cropped, blurred or otherwise unreadable.
  unreadable,
}

class ReceiptLine {
  const ReceiptLine({
    required this.printedName,
    this.variant,
    required this.quantity,
    required this.match,
    this.productId,
  });

  final String printedName;
  final String? variant;

  /// Null when the quantity could not be read.
  final int? quantity;
  final ReceiptLineMatch match;

  /// Set for [ReceiptLineMatch.catalog].
  final int? productId;
}

/// The parsed receipt before validation.
class ReceiptRead {
  const ReceiptRead({
    this.orderNumber,
    required this.lines,
    this.printedUnits,
    this.skippedItems = false,
    this.wholeReceiptVisible = true,
    this.problem,
  });

  /// Supplied for manual orders. A scan gets a local number on acceptance.
  final String? orderNumber;
  final List<ReceiptLine> lines;

  /// A legible item total, independent of how many rows were recognized.
  final int? printedUnits;
  final bool skippedItems;

  /// False if the receipt is cut off, so lines may be missing.
  final bool wholeReceiptVisible;

  /// Why the read is incomplete, in words the packer can act on.
  final String? problem;
}

enum ReceiptRejection {
  /// No readable items or missing information in a manual order.
  unreadable,

  /// An ambiguous product or variant. Same handling as [unreadable].
  unmatched,

  /// The supplied number has already been used on this phone.
  duplicate,
}

sealed class ReceiptCheck {
  const ReceiptCheck();
}

final class OrderAccepted extends ReceiptCheck {
  const OrderAccepted({
    required this.orderNumber,
    required this.lines,
    this.receiptWarning,
  });

  final String orderNumber;
  final String? receiptWarning;

  /// Grouped lines in first-appearance order, all at zero packed.
  final List<OrderLine> lines;

  int get totalUnits => lines.fold(0, (sum, l) => sum + l.expected);
}

final class OrderRejected extends ReceiptCheck {
  const OrderRejected(this.reason, this.detail);

  final ReceiptRejection reason;
  final String detail;
}

/// Scans keep usable items without guessing variants or quantities. Manual
/// orders must be valid in full.
ReceiptCheck validateReceipt(
  ReceiptRead read, {
  required Map<int, CatalogProduct> catalog,
  required Set<String> usedNumbers,
  bool manual = false,
}) {
  final number = read.orderNumber?.trim() ?? '';
  if (manual && number.isEmpty) {
    return const OrderRejected(
      ReceiptRejection.unreadable,
      'Enter an order number',
    );
  }

  final items = <_Item>[];
  OrderRejected? firstProblem;
  for (final line in read.lines) {
    final q = line.quantity;
    if (q == null || q <= 0) {
      firstProblem ??= OrderRejected(
        ReceiptRejection.unreadable,
        'Unclear quantity for "${line.printedName}"',
      );
      continue;
    }
    switch (line.match) {
      case ReceiptLineMatch.unreadable:
        firstProblem ??= OrderRejected(
          ReceiptRejection.unreadable,
          'Unreadable line "${line.printedName}"',
        );
      case ReceiptLineMatch.ambiguous:
        firstProblem ??= OrderRejected(
          ReceiptRejection.unmatched,
          '"${line.printedName}" matches more than one product or size in '
          'Restaurant & menu. Print the full name and size',
        );
      case ReceiptLineMatch.catalog:
        final product = catalog[line.productId];
        if (product == null) {
          firstProblem ??= OrderRejected(
            ReceiptRejection.unmatched,
            'Unknown product "${line.printedName}"',
          );
        } else {
          items.add(_Item.catalog(product, q));
        }
      case ReceiptLineMatch.offCatalog:
        if (line.printedName.trim().isEmpty) {
          firstProblem ??= const OrderRejected(
            ReceiptRejection.unreadable,
            'Off-catalog item without a name',
          );
        } else {
          items.add(_Item.offCatalog(line.printedName, line.variant, q));
        }
    }
  }
  if (firstProblem != null && (manual || items.isEmpty)) return firstProblem;
  if (items.isEmpty) {
    return OrderRejected(
      ReceiptRejection.unreadable,
      read.problem ?? 'No items found',
    );
  }
  if (number.isNotEmpty && usedNumbers.contains(number)) {
    return OrderRejected(
      ReceiptRejection.duplicate,
      'Order $number was already used on this phone. Enter a different number',
    );
  }
  // Compare units after validation, so skipped variants and repeated
  // products are accounted for without changing what can be packed.
  final units = items.fold(0, (sum, item) => sum + item.quantity);
  final printed = read.printedUnits;
  String? warning;
  if (printed != null && printed > units) {
    warning = '$units of $printed items read · Check receipt';
  } else if (printed != null && printed < units) {
    warning = 'Item count differs · Check receipt';
  } else if (firstProblem != null ||
      read.skippedItems ||
      !read.wholeReceiptVisible) {
    warning = 'Some items unclear · Check receipt';
  }
  return OrderAccepted(
    orderNumber: number.isEmpty ? _scanNumber(usedNumbers) : number,
    lines: _group(items),
    receiptWarning: warning,
  );
}

// The local store keys progress and history by number. Manual entries and
// orders saved by earlier app versions can already occupy a scan number.
String _scanNumber(Set<String> used) {
  var next = used.length + 1;
  while (used.contains('S$next')) {
    next++;
  }
  return 'S$next';
}

/// Manual entry requires an unused number and a complete list of catalog items.
ReceiptCheck validateManualOrder({
  required String orderNumber,
  required List<({int productId, int quantity})> items,
  required Map<int, CatalogProduct> catalog,
  required Set<String> usedNumbers,
}) => validateReceipt(
  ReceiptRead(
    orderNumber: orderNumber,
    lines: [
      for (final i in items)
        ReceiptLine(
          printedName: catalog[i.productId]?.label ?? '#${i.productId}',
          quantity: i.quantity,
          match: ReceiptLineMatch.catalog,
          productId: i.productId,
        ),
    ],
  ),
  catalog: catalog,
  usedNumbers: usedNumbers,
  manual: true,
);

class _Item {
  _Item.catalog(CatalogProduct p, this.quantity)
    : productId = p.id,
      name = p.name,
      variant = p.variant,
      key = 'p:${p.id}';

  _Item.offCatalog(String name, String? variant, this.quantity)
    : productId = null,
      name = name.trim(),
      variant = (variant?.trim().isEmpty ?? true) ? null : variant!.trim(),
      key = 'o:${_normalize(name)}|${_normalize(variant ?? '')}';

  final int? productId;
  final String name;
  final String? variant;
  final int quantity;
  final String key;

  static String _normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Identical products become one line, in first-appearance order. Off-catalog
/// items group by printed name and variant together.
List<OrderLine> _group(List<_Item> items) {
  final byKey = <String, ({_Item first, int quantity})>{};
  for (final item in items) {
    final seen = byKey[item.key];
    byKey[item.key] = (
      first: seen?.first ?? item,
      quantity: (seen?.quantity ?? 0) + item.quantity,
    );
  }
  var lineId = 1;
  return [
    for (final g in byKey.values)
      OrderLine(
        lineId: lineId++,
        productId: g.first.productId,
        name: g.first.name,
        variant: g.first.variant,
        expected: g.quantity,
      ),
  ];
}
