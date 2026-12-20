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
  group('visible labels', () {
    final lines = order1044().lines;
    String? hint(List<String> rows) =>
        matchVisibleLabel(rows, demoCatalog.values, lines)?.caption;

    test('accepts a name fragment or a label surrounded by other text', () {
      expect(hint(['FRIES']), 'Show full label · French fries');
      expect(
        hint(['Fresh French fries today']),
        'Show full label · French fries',
      );
      expect(hint(['Fanta']), 'Show full label · Fanta Orange 0.5 L');
      expect(hint(['cola']), 'Not ordered · Coca-Cola 0.5 L');
      expect(
        matchVisibleLabel(
          ['fries'],
          demoCatalog.values,
          [lines[1].withPacked(1)],
        )?.caption,
        'Already packed · French fries',
      );
    });

    test('keeps exact matches and rejects ambiguous partial names', () {
      final catalog = [
        ...demoCatalog.values,
        const CatalogProduct(id: 20, name: 'French fries with cheese'),
        const CatalogProduct(id: 21, name: 'Fanta Orange', variant: '1 L'),
      ];
      String? match(String row) =>
          matchVisibleLabel([row], catalog, lines)?.caption;
      expect(match('French fries'), 'Label matches French fries');
      expect(match('fries'), isNull);
      expect(match('Fanta Orange'), isNull);
      expect(match('Fanta 500 ml'), 'Show full label · Fanta Orange 0.5 L');
      expect(match('Fanta 1 L'), 'Not ordered · Fanta Orange 1 L');
      expect(
        matchVisibleLabel(['Fanta', '500 ml'], catalog, lines)?.lineId,
        isNull,
      );
      expect(
        matchVisibleLabel(['Fanta Orange', '500 ml'], catalog, lines)?.lineId,
        5,
      );
    });

    test('size codes and numbers alone cannot identify a receipt item', () {
      const items = [
        OrderLine(lineId: 1, productId: null, name: 'FRI M', expected: 1),
        OrderLine(
          lineId: 2,
          productId: null,
          name: 'FANTA 0.5 PET',
          expected: 1,
        ),
      ];
      expect(matchVisibleLabel(['M'], [], items), isNull);
      expect(matchVisibleLabel(['0.5'], [], items), isNull);
      expect(
        matchVisibleLabel(['FRI'], [], items)?.caption,
        'Show full label · FRI M',
      );
    });

    test('ignores noise, conflicting labels and multiple products', () {
      for (final row in [
        '500 ml',
        'apple pieces',
        'Fanta 1 L',
        'Fanta Grape 500 ml',
      ]) {
        expect(hint([row]), isNull, reason: row);
      }
      expect(hint(['Fanta', '1 L']), isNull);
      expect(hint(['fries', 'nuggets']), isNull);
      expect(hint(['French fries', 'nuggets']), isNull);
    });
  });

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
