import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/catalog/local_menu_reader.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/receipt.dart';
import 'package:packcheck/features/vision/data/local_ocr.dart';
import 'package:packcheck/features/vision/data/local_receipt_reader.dart';

import '../../support/mock_ocr.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final jpeg = Uint8List.fromList([0xff, 0xd8, 1, 2, 3]);
  const cola = CatalogProduct(id: 7, name: 'Coca-Cola', variant: '0.5 L');
  const fries = CatalogProduct(id: 5, name: 'Fries', variant: 'Medium');

  test(
    'only the JPEG crosses the channel and columns rejoin in print order',
    () async {
      mockOcr((bytes) async {
        expect(bytes, jpeg);
        return [
          box('#1044', .1),
          box('Fries Medium', .2),
          box('Fanta Orange 0.5 L', .3),
          box('Items: 3', .4),
          box('1', .31, left: .7),
          box('2', .19, left: .7),
        ];
      });
      final read = await readLocalReceipt(jpeg: jpeg, catalog: [cola, fries]);
      expect(read.orderNumber, isNull);
      expect(read.wholeReceiptVisible, isTrue);
      expect(read.lines.map((l) => l.match), [
        ReceiptLineMatch.catalog,
        ReceiptLineMatch.offCatalog,
      ]);
      expect(read.lines.map((l) => l.quantity), [2, 1]);
      expect(read.lines.first.productId, 5);
      expect(read.lines.last.productId, isNull);
    },
  );

  test('ignores blurry invoice headers and totals', () async {
    final rows = [
      box('***', .05, confidence: .3),
      box('Заказ Nº 141', .15),
      box('Customer', .22, confidence: .3),
      box('Наименование', .3),
      box('K-во Цена Сумма', .3, left: .5),
      box('Fries Medium', .4),
      box('1 порц х', .47),
      box('0 0', .47, left: .6),
      box('Количество блюд:', .55),
      box('1', .55, left: .6),
      box('***', .7, confidence: .3),
    ];
    mockOcr((_) async => rows);
    Future<ReceiptRead> read() =>
        readLocalReceipt(jpeg: jpeg, catalog: [fries]);
    final result = await read();
    expect(result.lines.single.productId, fries.id);
    expect(result.lines.single.quantity, 1);
    expect(result.skippedItems, isFalse);

    for (final index in [1, 3, 9]) {
      rows[index]['confidence'] = .3;
    }
    expect((await read()).lines.single.productId, fries.id);
    for (final index in [5, 6]) {
      rows[index]['confidence'] = .3;
      expect((await read()).lines, isEmpty);
      rows[index]['confidence'] = .95;
    }
    rows.add(box('Burger', .36, left: 0));
    expect((await read()).lines.single.productId, fries.id);
  });

  test(
    'a blurry invoice row breaks the pair without losing later items',
    () async {
      mockOcr(
        (_) async => [
          box('Заказ № 141', .1),
          box('Наименование К-во Цена Сумма', .2),
          box('Fries Medium', .3),
          box('2 порц х', .4, confidence: .3),
          box('Burger', .5, left: 0),
          box('3 шт х', .6),
          box('Coca-Cola 0.5 L', .7),
          box('1 шт х', .8),
          box('Количество блюд: 6', .9),
        ],
      );
      final read = await readLocalReceipt(jpeg: jpeg, catalog: [cola, fries]);
      expect(read.problem, isNull);
      expect(read.lines.single.productId, cola.id);
      expect(read.lines.single.quantity, 1);
    },
  );

  test('a tilted invoice keeps the next name separate from a quantity and its prices', () async {
    mockOcr(
      (_) async => [
        box('Заказ Nº 141', .1),
        box('Наименование K-в0 Цена Сумма', .2),
        box('Coca-Cola 0.5 L', .30),
        box('1 шт х 12 000', .36, left: .5),
        box('12 000', .37, left: .75, confidence: .3),
        box('Fries Medium', .38),
        box('2 порц х 4 000 8 000', .44, left: .5),
        box('Количество блюд: 3', .50),
      ],
    );
    final read = await readLocalReceipt(jpeg: jpeg, catalog: [cola, fries]);
    expect(read.lines.map((l) => (l.productId, l.quantity)), [(7, 1), (5, 2)]);
  });

  test('skips a clipped or low-confidence ticket row', () async {
    for (final uncertain in [
      box('1 x Burger', .3, confidence: .2),
      box('1 x Burger', .3, left: 0),
    ]) {
      mockOcr(
        (_) async => [
          box('#1044', .1),
          box('2 x Fries Medium', .2),
          uncertain,
          box('1 x Fanta', .4),
          box('Items: 4', .5),
        ],
      );
      final read = await readLocalReceipt(jpeg: jpeg, catalog: [fries]);
      expect(read.wholeReceiptVisible, isTrue);
      expect(read.skippedItems, isTrue);
      expect(read.problem, isNull);
      expect(read.lines.map((l) => (l.printedName, l.quantity)), [
        ('Fries', 2),
        ('Fanta', 1),
      ]);
    }
  });

  test(
    'a blurry gap between products is flagged without a printed total',
    () async {
      final blurred = box('???', .3, confidence: .2);
      final rows = [box('2 x Fries Medium', .2), blurred];
      mockOcr((_) async => rows);
      Future<ReceiptRead> read() =>
          readLocalReceipt(jpeg: jpeg, catalog: [fries]);
      expect((await read()).skippedItems, isFalse);
      rows.add(box('1 x Fanta', .4));
      final result = await read();
      expect(result.skippedItems, isTrue);
      expect(result.printedUnits, isNull);
      expect(result.lines, hasLength(2));
    },
  );

  test('empty receipts prompt the packer to reframe the photo', () async {
    mockOcr((_) async => []);
    final read = await readLocalReceipt(jpeg: jpeg, catalog: [fries]);
    expect(read.wholeReceiptVisible, isFalse);
    expect(read.problem, contains('No text found'));
  });

  test('platform failures are sanitized and never retried', () async {
    var calls = 0;
    mockOcr((_) async {
      calls++;
      throw PlatformException(code: 'recognition', message: 'private receipt');
    });
    await expectLater(
      readLocalReceipt(jpeg: jpeg, catalog: [cola]),
      throwsA(OcrFailure.unavailable),
    );
    expect(calls, 1);
  });

  testWidgets('local OCR times out on a stalled platform call', (tester) async {
    final result = Completer<Object?>();
    mockOcr((_) => result.future);
    final check = expectLater(readTextRows(jpeg), throwsA(OcrFailure.timeout));
    await tester.pump(const Duration(seconds: 15));
    await check;
    result.complete([]);
  });

  test(
    'menu pages yield editable drafts with sizes and prices for review',
    () async {
      final pages = [
        jpeg,
        Uint8List.fromList([3]),
      ];
      final received = <Uint8List>[];
      mockOcr((bytes) async {
        received.add(bytes);
        return received.length == 1
            ? [
                box('MENU', .1),
                box('Coca-Cola 0.5 L', .2),
                box('12 000 UZS', .2, left: .7),
                box('Cheeseburger ... 5,50', .3),
                box('Unreadable', .4, confidence: .4),
              ]
            : boxes(['Coca-Cola 0.5 L 13000', 'Apple pie', r'Fries $2.00']);
      });
      final products = <Product>[];
      mergeMenu(products, await readLocalMenu(pages));
      expect(received, pages);
      expect(products.map((p) => (p.name, p.variant, p.price)), [
        ('Coca-Cola', '0.5 L', 12000),
        ('Cheeseburger', null, 5.5),
        ('Apple pie', null, null),
        ('Fries', null, 2),
      ]);
      expect(products.first.review, contains('Conflicting prices'));
      expect(products.every((p) => p.review != null), isTrue);
    },
  );

  test(
    'an unreadable page fails the batch before it changes inventory',
    () async {
      mockOcr((bytes) async => bytes.isEmpty ? [] : boxes(['Burger 15']));
      final products = [Product(name: 'Fries')];
      await expectLater(() async {
        mergeMenu(products, await readLocalMenu([jpeg, Uint8List(0)]));
      }, throwsA(isA<FormatException>()));
      expect(products.single.name, 'Fries');
    },
  );
}
