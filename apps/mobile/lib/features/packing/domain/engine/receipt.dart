import 'order.dart';

/// How the vision client matched one printed receipt line to the catalog.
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

/// The `receipt` vision operation's result, before validation.
class ReceiptRead {
  const ReceiptRead({
    required this.orderNumber,
    required this.lines,
    this.wholeReceiptVisible = true,
    this.problem,
  });

  final String? orderNumber;
  final List<ReceiptLine> lines;

  /// False if the receipt is cut off, so lines may be missing.
  final bool wholeReceiptVisible;

  /// Why the read is incomplete, in words the packer can act on.
  final String? problem;
}

enum ReceiptRejection {
  /// Missing or unclear order number, lines or quantities. Ask the packer to
  /// reposition the receipt; manual entry is available.
  unreadable,

  /// An ambiguous product or variant. Same handling as [unreadable].
  unmatched,

  /// This order number was already started in the session. Wait for a
  /// different receipt.
  duplicate,
}

sealed class ReceiptCheck {
  const ReceiptCheck();
}

final class OrderAccepted extends ReceiptCheck {
  const OrderAccepted({required this.orderNumber, required this.lines});

  final String orderNumber;

  /// Grouped lines in first-appearance order, all at zero packed.
  final List<OrderLine> lines;

  int get totalUnits => lines.fold(0, (sum, l) => sum + l.expected);
}

final class OrderRejected extends ReceiptCheck {
  const OrderRejected(this.reason, this.detail);

  final ReceiptRejection reason;
  final String detail;
}

/// Validates a whole receipt read. Never skips an uncertain line or guesses a
/// variant: any doubt rejects the entire receipt and starts no order.
ReceiptCheck validateReceipt(
  ReceiptRead read, {
  required Map<int, CatalogProduct> catalog,
  required Set<String> usedNumbers,
  bool manual = false,
}) {
  final number = read.orderNumber?.trim() ?? '';
  if (!read.wholeReceiptVisible) {
    return OrderRejected(
      ReceiptRejection.unreadable,
      read.problem ?? 'Could not read the full receipt',
    );
  }
  if (number.isEmpty) {
    return OrderRejected(
      ReceiptRejection.unreadable,
      manual
          ? 'Enter an order number'
          : 'No order number found. Print it as "Order #1042"',
    );
  }
  if (read.lines.isEmpty) {
    return const OrderRejected(ReceiptRejection.unreadable, 'No items found');
  }
  for (final line in read.lines) {
    final q = line.quantity;
    if (q == null || q <= 0) {
      return OrderRejected(
        ReceiptRejection.unreadable,
        'Unclear quantity for "${line.printedName}"',
      );
    }
    switch (line.match) {
      case ReceiptLineMatch.unreadable:
        return OrderRejected(
          ReceiptRejection.unreadable,
          'Unreadable line "${line.printedName}"',
        );
      case ReceiptLineMatch.ambiguous:
        return OrderRejected(
          ReceiptRejection.unmatched,
          '"${line.printedName}" matches more than one product or size in '
          'Restaurant & menu. Print the full name and size',
        );
      case ReceiptLineMatch.catalog:
        // An invalid model-supplied ID is never proof the item is absent.
        if (line.productId == null || !catalog.containsKey(line.productId)) {
          return OrderRejected(
            ReceiptRejection.unmatched,
            'Unknown product "${line.printedName}"',
          );
        }
      case ReceiptLineMatch.offCatalog:
        if (line.printedName.trim().isEmpty) {
          return const OrderRejected(
            ReceiptRejection.unreadable,
            'Off-catalog item without a name',
          );
        }
    }
  }
  if (usedNumbers.contains(number)) {
    return OrderRejected(
      ReceiptRejection.duplicate,
      'Order $number was already used on this phone. '
      '${manual ? 'Enter a different number' : 'Print a receipt with a new order number'}',
    );
  }
  return OrderAccepted(
    orderNumber: number,
    lines: _group([
      for (final line in read.lines)
        line.match == ReceiptLineMatch.catalog
            ? _Item.catalog(catalog[line.productId]!, line.quantity!)
            : _Item.offCatalog(line.printedName, line.variant, line.quantity!),
    ]),
  );
}

/// Manual fallback: a complete order of catalog products only. Uses the same
/// checks as a receipt read.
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
