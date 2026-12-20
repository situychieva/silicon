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
  test('reads a delivery invoice and ignores customer and payment details', () {
    // Apple Vision rows with customer details removed. One free item has
    // no recognized prices, and the quantity heading mixes alphabets.
    const dishes = [
      ('COCA COLA 0.5 PET', '1 шт х 12 000 12 000'),
      ('FANTA 0.5 PET', '1 шт х 12 000 12 000'),
      ('FUSE TEA PERSIK 0.5', '1 шт х 12 000 12 000'),
      ('SUV BONAQUA 0.5', '1 шт X 6 000 6 000'),
      ('KETCHUP CHILI', '1 порц х 4 000 4 000'),
      ('SARIMSOQLI', '1 порц х 4 000 4 000'),
      ('DONAR BURGER', '1 порц x 34 000 34 000'),
      ('SHAURMA L ACHCHIQ', '1 порц х 39 000 39 000'),
      ('SHAURMA L PISHLOQLI', '1 порц х 42 000 42 000'),
      ('FRI M', '1 порц х 20 000 20 000'),
      ('PISHLOQLI', '1 порц х 4 000 4 000'),
      ('SENDVICH ORIGINAL PODARKA', '1 порц х'),
      ('CRAFT PAKET', '1 порц х 1 000 1 000'),
    ];
    final order = check([
      'НАКЛАДНАЯ',
      'Заказ Nº 141',
      'Номер заказа во внешн',
      'ей системе: 123456',
      'Количество человек: 1',
      'Наименование K-BO Цена Сумма',
      '--------------------------',
      for (final (name, quantity) in dishes) ...[name, quantity],
      'Количество блюд : 13',
      'Подытог: 190 000',
      'Доставка 14 000',
      'Итого к оплате: 204 000',
      'Карта CLICK DOSTAVKA (проведена) 204 000',
      'Комментарий к заказу:',
      'Ne Delever: 123456',
      'СПАСИБО! ЖДЕМ ВАС СНОВА!',
    ]) as OrderAccepted;
    expect(order.totalUnits, 13);
    expect(order.receiptWarning, isNull);
    expect(order.lines.map((l) => l.name), dishes.map((d) => d.$1));
  });

  test('skips broken invoice pairs and resumes at the next name', () {
    final order = check([
      'Заказ № 12',
      'Наименование К-во Цена Сумма',
      'French fries',
      '2 порц × 4 000 8 000',
      'Burger',
      '0 шт х 0 0',
      '???',
      '3 шт х',
      'Cheeseburger',
      '2 ? х 4 000 8 000',
      '1 шт х',
      'Chicken nuggets',
      'Apple pie',
      '1 шт х',
      'No quantity',
      'Количество блюд: 9',
    ]) as OrderAccepted;
    expect(order.lines.map((line) => (line.productId, line.expected)), [
      (fries, 2),
      (pie, 1),
    ]);
    expect(order.receiptWarning, '3 of 9 items read · Check receipt');
  });

  test('an invoice needs only adjacent item and quantity rows', () {
    const pair = ['French fries', '2 порц × 4 000 8 000'];
    for (final rows in [
      pair,
      ['Заказ № 12', 'Наименование К-во Цена Сумма', ...pair],
      [...pair, 'Количество блюд: 5', 'Payment', '1 шт х'],
    ]) {
      final order = check(rows) as OrderAccepted;
      expect(order.lines.single.productId, fries);
      expect(order.lines.single.expected, 2);
    }
    for (final rows in [
      ['Burger', '0 шт х 0 0'],
      ['Burger', '2 ? х 4 000 8 000'],
      ['1шт х', '2 шт х'],
    ]) {
      expect(check(rows), isA<OrderRejected>(), reason: rows.toString());
    }
  });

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
      expect(order.lines.map((l) => (l.productId, l.expected)), [
        (cheeseburger, 2),
        (fries, 2),
        (cola, 1),
        (null, 2),
      ]);
      expect(order.lines.last.name, 'Fanta Orange');
      expect(order.lines.last.variant, '0.5 L');
      expect(order.receiptWarning, isNull);
    },
  );

  test('compares printed units to accepted quantities, not rows', () {
    const rows = ['2 x French fries', 'French fries x1', '2 x Fanta'];
    String? warning(List<String> input) =>
        (check(input) as OrderAccepted).receiptWarning;
    expect(warning(rows), isNull);
    expect(warning([...rows, 'Items: 5']), isNull);
    expect(warning([...rows, 'Items: 6']), '5 of 6 items read · Check receipt');
    expect(warning([...rows, '4 items']), 'Item count differs · Check receipt');
    expect(warning([...rows, 'Pie x?']), 'Some items unclear · Check receipt');
    expect(warning(['Order #123', ...rows, 'Total 95000']), isNull);
  });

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

  test('skips malformed rows, preserving valid items on either side', () {
    final order = check([
      '#1',
      'Item Qty',
      'Cheeseburger 1',
      'French fries',
      'Apple pie 0',
      'French fries x?',
      'French fries 12.00',
      'French fries 1 2',
      '1 x French fries x2',
      'Table 2',
      'Subtotal 12',
      '2 x',
      'Fanta Orange 2',
      'Cheeseburger 1',
      'Items: 6',
      'Total 15.00',
      'Store hours',
    ]) as OrderAccepted;
    expect(order.lines.map((line) => (line.name, line.expected)), [
      ('Cheeseburger', 2),
      ('Fanta Orange', 2),
    ]);
    expect(order.totalUnits, 4);
  });

  test('accepts the item list alone and ignores printed order numbers', () {
    for (final rows in [
      ['1 x French fries'],
      ['French fries x1', 'Items: 2'],
      ['Item Qty', 'French fries 1'],
      ['French fries 1', 'Items: 1'],
      ['#1', '#2', 'French fries 1', 'Items: 1'],
      ['Order 1042', 'French fries 1', 'Items: 1'],
      ['Заказ № 141', 'French fries 1', 'Items: 1'],
      ['Buyurtma № 17', 'French fries 1', 'Items: 1'],
      ['Apple pie 25000', 'French fries 1', 'Items: 2'],
      ['1 x French fries', '3 шт х'],
      ['#1', '1 x French fries', 'Total 10', 'Apple pie 1'],
    ]) {
      final order =
          check(rows, used: {'1', '2', '1042', '141'}) as OrderAccepted;
      expect(order.lines.map((l) => l.productId), [
        fries,
      ], reason: rows.toString());
      expect(order.totalUnits, 1);
    }
  });

  test('prices and malformed rows alone cannot start an order', () {
    for (final rows in [
      ['#1', 'French fries 12', 'Total 12'],
      ['#1', 'French fries 25000', 'Total 25000'],
      ['#1', 'Item Qty', 'Apple pie 0', 'French fries x?', 'Total 15.00'],
      ['Order #7', 'Cheeseburger', 'End'],
      ['Order #7', 'End'],
    ]) {
      final result = check(rows) as OrderRejected;
      expect(
        result.reason,
        ReceiptRejection.unreadable,
        reason: rows.toString(),
      );
      expect(result.detail, contains('No readable items'));
    }
  });

  test('skips ambiguous matches and rejects a ticket with no clear items', () {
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
      '1 x Cola',
      '1 x Coca-Cola 1 L',
      '1 x French fries',
      'Items: 3',
    ], catalog: products);
    expect((order as OrderAccepted).lines.single.productId, 8);
    expect(order.receiptWarning, '1 of 3 items read · Check receipt');
    final noCount = check(['1 x Cola', '1 x Coca-Cola 1 L'], catalog: products);
    expect(
      (noCount as OrderAccepted).receiptWarning,
      'Some items unclear · Check receipt',
    );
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
