import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/receipt.dart';
import 'package:packcheck/features/vision/domain/receipt_parser.dart';

import '../packing/engine/script.dart';

ReceiptCheck check(
  List<String> rows, {
  Map<int, CatalogProduct> catalog = demoCatalog,
  Set<String> used = const {},
}) => validateReceipt(
  parseReceipt(rows, catalog.values.toList()),
  catalog: catalog,
  usedNumbers: used,
);

void main() {
  test(
    'reads mixed quantities, groups duplicates and keeps off-catalog sizes',
    () {
      final order = check([
        'Burger House',
        'Order #001044',
        'Item   Qty',
        '--------------',
        'Cheeseburger 2',
        'French fries × 1',
        '1x Coca Cola 500 ml',
        '2 x Fanta Orange 0.5 L',
        'French fries x1',
        'Items: 7',
        'Total 34.50',
      ]) as OrderAccepted;
      expect(order.orderNumber, '001044');
      expect(order.lines.map((l) => (l.productId, l.expected)), [
        (cheeseburger, 2),
        (fries, 2),
        (cola, 1),
        (null, 2),
      ]);
      expect(order.lines.last.name, 'Fanta Orange');
      expect(order.lines.last.variant, '0.5 L');
    },
  );

  test('keeps prices separate from quantities', () {
    final order = check([
      'Buyurtma № 17',
      '2 x French fries 3.50',
      'Apple pie x1 2.50',
      'Jami 9.50',
    ]) as OrderAccepted;
    expect(order.lines.map((l) => (l.productId, l.expected)), [
      (fries, 2),
      (pie, 1),
    ]);
  });

  test('rejects incomplete orders and uncertain rows', () {
    for (final rows in [
      ['French fries 1', 'Items: 1'],
      ['#1', 'French fries 1'],
      ['#1', 'French fries 1', 'Items: 2'],
      ['#1', '1 x French fries', 'Total 10', 'Apple pie 1'],
      ['#1', 'French fries 12', 'Total 12'],
      ['#1', 'French fries 25000', 'Total 25000'],
      ['#1', '1 x French fries', 'Items: 1', 'Items: 2'],
      ['#1', '#2', 'French fries 1', 'Items: 1'],
      for (final bad in [
        'French fries',
        'Apple pie 0',
        'French fries x?',
        'French fries 12.00',
        'French fries 1 2',
        '1 x French fries x2',
        'Table 2',
        'Subtotal 12',
        '2 x',
      ])
        ['#1', 'Item Qty', 'Cheeseburger 1', bad, 'Total 15.00'],
    ]) {
      expect(check(rows), isA<OrderRejected>(), reason: rows.toString());
    }
  });

  test('rejects unclear variants and duplicate catalog labels', () {
    const products = {
      ...demoCatalog,
      8: CatalogProduct(id: 8, name: 'Coca-Cola', variant: '1 L'),
      12: CatalogProduct(id: 12, name: 'Coca-Cola'),
      10: CatalogProduct(id: 10, name: 'French fries'),
    };
    for (final item in ['Cola', 'Coca-Cola', 'French fries']) {
      final order = check(['#1', '1 x $item', 'Items: 1'], catalog: products);
      expect((order as OrderRejected).reason, ReceiptRejection.unmatched);
    }
    final order = check([
      '#1',
      '1 x Coca-Cola 1 L',
      'Items: 1',
    ], catalog: products);
    expect((order as OrderAccepted).lines.single.productId, 8);
  });

  test('uses the same reserved order numbers as manual entry', () {
    final order = check(['#1042', '1 Cheeseburger', '1 item'], used: {'1042'});
    expect((order as OrderRejected).reason, ReceiptRejection.duplicate);
  });

  test('explains why an incomplete receipt was rejected', () {
    String reason(List<String> rows) => (check(rows) as OrderRejected).detail;

    expect(
      reason(['Burger House', '1 x Cheeseburger', 'End']),
      contains('No order number'),
    );
    expect(
      reason(['Order #7', '1 x Cheeseburger']),
      contains('end of the receipt is missing'),
    );
    expect(
      reason(['Order #7', 'Cheeseburger', 'End']),
      contains('No quantity on "Cheeseburger"'),
    );
    expect(
      reason(['Order #7', '1 x Cheeseburger', 'Items: 2']),
      contains('Read 1 item but the receipt says 2'),
    );
    expect(
      reason(['Order #7', 'Order #8', 'End']),
      contains('Two order numbers'),
    );
    expect(reason(['Order #7', 'End']), contains('No items'));
  });

  test('manual entry rejections ask to enter, not print', () {
    String reason(String number, Set<String> used) => (validateManualOrder(
      orderNumber: number,
      items: [(productId: cheeseburger, quantity: 1)],
      catalog: demoCatalog,
      usedNumbers: used,
    ) as OrderRejected).detail;

    expect(reason('', {}), 'Enter an order number');
    expect(reason('7', {'7'}), contains('Enter a different number'));
    expect(reason('7', {'7'}), isNot(contains('Print')));
  });
}
