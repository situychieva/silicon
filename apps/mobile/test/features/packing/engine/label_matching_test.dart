import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/domain/engine/label_matching.dart';
import 'package:packcheck/features/packing/domain/engine/observation.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';

import 'script.dart';

LabelOutcome read(
  String? name,
  String? variant, {
  String? name2,
  String? variant2,
  bool same = true,
  List<OrderLine>? lines,
}) => matchLabel(
  views: [
    (name: name, variant: variant),
    (name: name2 ?? name, variant: variant2 ?? variant),
  ],
  sameSingleItem: same,
  lines: lines ?? order1044().lines,
);

void main() {
  test('500 ml matches the 0.5 L off-catalog line', () {
    expect(
      read('Fanta Orange', '500 ml'),
      isA<LabelMatchedLine>().having((m) => m.lineId, 'lineId', 5),
    );
    expect(read('FANTA orange', '0,5l'), isA<LabelMatchedLine>());
  });

  test('a variant readable in just one view needs review', () {
    expect(read('Fanta Orange', null, variant2: '500 ml'), isA<LabelUnclear>());
  });
  test('a hidden size waits for confirmation', () {
    expect(read('Fanta Orange', null), isA<LabelUnclear>());
  });

  test('the right size alone cannot establish the flavor', () {
    expect(read('Fanta', '500 ml'), isA<LabelUnclear>());
    expect(
      read('Fanta', 'Orange 500 ml', variant2: '500 ml'),
      isA<LabelUnclear>(),
    );
    expect(
      read('Fanta', 'Orange 500 ml', variant2: 'Grape 500 ml'),
      isA<LabelUnclear>(),
    );
  });

  test('the same flavor can appear in the name or the variant', () {
    expect(
      read('Fanta', 'Orange 500 ml', name2: 'Fanta Orange', variant2: '0.5 L'),
      isA<LabelMatchedLine>().having((m) => m.lineId, 'lineId', 5),
    );
  });

  test('a combined flavor and size must match the entire variant', () {
    const lines = [
      OrderLine(
        lineId: 1,
        productId: null,
        name: 'Fanta',
        variant: 'Orange 0.5 L',
        expected: 1,
      ),
    ];
    expect(read('Fanta', '500 ml', lines: lines), isA<LabelUnclear>());
    expect(read('Fanta', 'Grape 500 ml', lines: lines), isA<LabelNotOnOrder>());
    expect(
      read('Fanta', 'Orange 500 ml', variant2: 'Orange 0,5l', lines: lines),
      isA<LabelMatchedLine>(),
    );
  });

  test('an unreadable name or a disagreeing view is unclear', () {
    expect(read(null, '500 ml'), isA<LabelUnclear>());
    expect(
      read('Fanta Orange', '500 ml', name2: 'Sprite'),
      isA<LabelUnclear>(),
    );
    expect(read('Fanta Orange', '500 ml', same: false), isA<LabelUnclear>());
    expect(
      read('Fanta Orange', '500 ml', variant2: '1 L'),
      isA<LabelUnclear>(),
    );
  });

  test('a clearly read other size is not on the order', () {
    expect(
      read('Fanta Orange', '1 L'),
      isA<LabelNotOnOrder>().having(
        (n) => n.observed,
        'observed',
        'Fanta Orange 1 L',
      ),
    );
  });

  test('a product absent from the order is not on the order', () {
    expect(read('Pepsi', '330 ml'), isA<LabelNotOnOrder>());
  });

  test('a completed off-catalog line no longer matches', () {
    final lines = [
      for (final l in order1044().lines)
        if (l.lineId == 5)
          OrderLine(
            lineId: 5,
            productId: null,
            name: l.name,
            variant: l.variant,
            expected: 1,
            packed: 1,
          )
        else
          l,
    ];
    expect(
      read('Fanta Orange', '500 ml', lines: lines),
      isNot(isA<LabelMatchedLine>()),
    );
  });
}
