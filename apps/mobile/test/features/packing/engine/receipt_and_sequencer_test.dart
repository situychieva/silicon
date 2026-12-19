import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/domain/engine/frame_sequencer.dart';
import 'package:packcheck/features/packing/domain/engine/receipt.dart';

import 'script.dart';

ReceiptLine _cat(int id, {int? qty = 1, String name = 'x'}) => ReceiptLine(
  printedName: name,
  quantity: qty,
  match: ReceiptLineMatch.catalog,
  productId: id,
);

ReceiptLine _off(String name, String? variant, {int qty = 1}) => ReceiptLine(
  printedName: name,
  variant: variant,
  quantity: qty,
  match: ReceiptLineMatch.offCatalog,
);

ReceiptCheck _check(ReceiptRead read, {Set<String> used = const {}}) =>
    validateReceipt(read, catalog: demoCatalog, usedNumbers: used);

void main() {
  group('receipt validation', () {
    test('#1042 starts five lines at 0/5 in receipt order', () {
      final result = _check(
        ReceiptRead(
          orderNumber: ' 1042 ',
          lines: [
            for (final p in [cheeseburger, fries, nuggets, pie, cola]) _cat(p),
          ],
        ),
      );
      result as OrderAccepted;
      expect(result.orderNumber, '1042');
      expect(result.lines.map((l) => l.lineId), [1, 2, 3, 4, 5]);
      expect(result.lines.map((l) => l.productId), [
        cheeseburger,
        fries,
        nuggets,
        pie,
        cola,
      ]);
      expect(result.lines.every((l) => l.packed == 0), isTrue);
      expect(result.totalUnits, 5);
    });

    test('#1044 keeps Fanta as an off-catalog line', () {
      final result = _check(
        ReceiptRead(
          orderNumber: '1044',
          lines: [_cat(cheeseburger), _off('Fanta Orange', '0.5 L')],
        ),
      );
      result as OrderAccepted;
      expect(result.lines.last.productId, isNull);
      expect(result.lines.last.label, 'Fanta Orange 0.5 L');
    });

    test('identical products group; two off-catalog sizes stay distinct', () {
      final result = _check(
        ReceiptRead(
          orderNumber: '1045',
          lines: [
            _cat(cola),
            _off('Fanta Orange', '0.5 L'),
            _off('Fanta Orange', '1 L'),
            _cat(cola, qty: 2),
            _off('fanta  orange', '0.5 l'),
          ],
        ),
      );
      result as OrderAccepted;
      expect(result.lines.map((l) => (l.lineId, l.label, l.expected)), [
        (1, 'Coca-Cola 0.5 L', 3),
        (2, 'Fanta Orange 0.5 L', 2),
        (3, 'Fanta Orange 1 L', 1),
      ]);
    });

    test('any doubt starts no order', () {
      ReceiptRejection? reason(ReceiptRead r) => switch (_check(r)) {
        OrderRejected(:final reason) => reason,
        OrderAccepted() => null,
      };
      expect(
        reason(ReceiptRead(orderNumber: null, lines: [_cat(cola)])),
        ReceiptRejection.unreadable,
      );
      expect(
        reason(
          ReceiptRead(
            orderNumber: '1',
            lines: [_cat(cola)],
            wholeReceiptVisible: false,
          ),
        ),
        ReceiptRejection.unreadable,
      );
      expect(
        reason(ReceiptRead(orderNumber: '1', lines: [_cat(cola, qty: null)])),
        ReceiptRejection.unreadable,
      );
      expect(
        reason(ReceiptRead(orderNumber: '1', lines: [_cat(cola, qty: 0)])),
        ReceiptRejection.unreadable,
      );
      expect(
        reason(
          const ReceiptRead(
            orderNumber: '1',
            lines: [
              ReceiptLine(
                printedName: 'Cola',
                quantity: 1,
                match: ReceiptLineMatch.ambiguous,
              ),
            ],
          ),
        ),
        ReceiptRejection.unmatched,
      );
      expect(
        reason(ReceiptRead(orderNumber: '1', lines: [_cat(999)])),
        ReceiptRejection.unmatched,
        reason: 'an invalid ID is not proof the item is absent',
      );
    });

    test('a used order number is a duplicate, even after verification', () {
      final result = _check(
        ReceiptRead(orderNumber: '1042', lines: [_cat(cola)]),
        used: {'1042'},
      );
      expect((result as OrderRejected).reason, ReceiptRejection.duplicate);
    });

    test('manual entry uses the same checks', () {
      expect(
        validateManualOrder(
          orderNumber: '1043',
          items: [(productId: fries, quantity: 2)],
          catalog: demoCatalog,
          usedNumbers: {},
        ),
        isA<OrderAccepted>(),
      );
      expect(
        validateManualOrder(
          orderNumber: '1043',
          items: [(productId: 404, quantity: 1)],
          catalog: demoCatalog,
          usedNumbers: {},
        ),
        isA<OrderRejected>(),
      );
    });
  });

  group('frame sequencer', () {
    test('releases results in capture order', () {
      final s = FrameSequencer<String>();
      for (final seq in [1, 2, 3]) {
        s.submitted(seq);
      }
      expect(s.completed(3, 'c'), isEmpty);
      expect(s.completed(2, 'b'), isEmpty);
      expect(s.completed(1, 'a'), [(1, 'a'), (2, 'b'), (3, 'c')]);
    });

    test('a failure is released in place as null', () {
      final s = FrameSequencer<String>();
      s
        ..submitted(1)
        ..submitted(2);
      expect(s.completed(2, 'b'), isEmpty);
      expect(s.completed(1, null), [(1, null), (2, 'b')]);
    });

    test('skipped sequence numbers do not block', () {
      final s = FrameSequencer<String>();
      s
        ..submitted(2)
        ..submitted(5);
      expect(s.completed(5, 'e'), isEmpty);
      expect(s.completed(2, 'b'), [(2, 'b'), (5, 'e')]);
    });

    test('bounds work in flight', () {
      final s = FrameSequencer<String>(maxInFlight: 2);
      s.submitted(1);
      expect(s.canSubmit, isTrue);
      s.submitted(2);
      expect(s.canSubmit, isFalse);
    });

    test('reset drops in-flight frames and ignores their late results', () {
      final s = FrameSequencer<String>();
      s.submitted(1);
      final old = s.generation;
      s.reset();
      expect(s.completed(1, 'late', generation: old), isEmpty);
      s.submitted(2);
      expect(s.completed(2, 'fresh', generation: s.generation), [(2, 'fresh')]);
      expect(() => s.submitted(2), throwsArgumentError);
    });
  });
}
