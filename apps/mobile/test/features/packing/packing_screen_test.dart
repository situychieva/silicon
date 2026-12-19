import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/app/env.dart';
import 'package:packcheck/features/packing/data/demo_packing_script.dart';
import 'package:packcheck/features/packing/domain/packing_view.dart';
import 'package:packcheck/features/packing/ui/packing_parts.dart';
import 'package:packcheck/features/packing/ui/packing_screen.dart';

/// iPhone 15 in landscape: 852 × 393 pt.
void _useLandscapePhone(
  WidgetTester tester, {
  Size size = const Size(852, 393),
}) {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = size * 3;
  addTearDown(tester.view.reset);
}

Future<void> _pump(
  WidgetTester tester, {
  PackingView? view,
  ApiMode mode = ApiMode.fake,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        envProvider.overrideWithValue(
          Env(apiMode: mode, apiBaseUrl: Uri.parse('http://localhost:8000')),
        ),
        if (view != null) packingViewProvider.overrideWithValue(view),
      ],
      child: const MaterialApp(home: PackingScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _next(WidgetTester tester) async {
  await tester.tapAt(const Offset(700, 200));
  await tester.pumpAndSettle();
}

String _progressText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('order-progress'))).data!;

ChecklistLine _line(int id, String name, {int expected = 1, int packed = 0}) =>
    ChecklistLine(
      lineId: id,
      product: ProductRef(name),
      expected: expected,
      packed: packed,
    );

void main() {
  testWidgets('steps through every slide of the packing demo', (tester) async {
    _useLandscapePhone(tester);
    await _pump(tester);

    // 01
    expect(find.text('Reading receipt…'), findsOneWidget);
    expect(find.text('Keep the receipt in view'), findsOneWidget);
    expect(find.text('#1042'), findsOneWidget);

    // 02
    await _next(tester);
    expect(find.text('Order #1042'), findsOneWidget);
    expect(_progressText(tester), '0/3 packed');
    expect(find.text('REMAINING'), findsOneWidget);
    for (final name in ['Cheeseburger', 'French fries', 'Coca-Cola']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('Ready to pack'), findsOneWidget);

    // 03
    await _next(tester);
    expect(find.text('Cheeseburger in hand'), findsOneWidget);
    expect(find.byKey(const Key('in-hand')), findsOneWidget);
    expect(_progressText(tester), '0/3 packed');

    // 04: the packed line drops off the checklist.
    await _next(tester);
    expect(find.text('Cheeseburger added'), findsOneWidget);
    expect(_progressText(tester), '1/3 packed');
    expect(find.text('Cheeseburger'), findsNothing);
    expect(find.byKey(const Key('in-hand')), findsNothing);

    // 05
    await _next(tester);
    expect(find.text('WRONG DRINK'), findsOneWidget);
    expect(find.text('Put Sprite back'), findsOneWidget);
    expect(find.text('Expected Coca-Cola'), findsOneWidget);
    expect(_progressText(tester), '1/3 packed');

    // 06
    await _next(tester);
    expect(find.text('Sprite set aside'), findsOneWidget);
    expect(find.byKey(const Key('alert-screen')), findsNothing);

    // 07
    await _next(tester);
    expect(find.text('Coca-Cola added'), findsOneWidget);
    expect(_progressText(tester), '2/3 packed');
    expect(find.text('French fries'), findsOneWidget);

    // 08
    await _next(tester);
    expect(find.text('MISSING ITEM'), findsOneWidget);
    expect(find.text('Add French fries'), findsOneWidget);
    expect(find.text('Keep the bag open'), findsOneWidget);

    // 09
    await _next(tester);
    expect(find.text('FINAL CHECK'), findsOneWidget);
    expect(find.text('Checking order…'), findsOneWidget);
    expect(_progressText(tester), '3/3 packed');

    // 10
    await _next(tester);
    expect(find.text('READY FOR DELIVERY'), findsOneWidget);
    expect(find.text('Order verified'), findsOneWidget);
    expect(find.text('You can seal the bag'), findsOneWidget);

    // 11
    await _next(tester);
    expect(find.text('Next order'), findsOneWidget);
    expect(find.text('Place a new receipt beside the bag'), findsOneWidget);
    expect(find.byKey(const Key('receipt-placeholder')), findsOneWidget);

    // Wraps around to the start.
    await _next(tester);
    expect(find.text('Reading receipt…'), findsOneWidget);
  });

  testWidgets('tapping the left third goes back', (tester) async {
    _useLandscapePhone(tester);
    await _pump(tester);

    await _next(tester);
    await _next(tester);
    expect(find.text('Cheeseburger in hand'), findsOneWidget);

    await tester.tapAt(const Offset(100, 200));
    await tester.pumpAndSettle();
    expect(find.text('Ready to pack'), findsOneWidget);
  });

  testWidgets('live mode waits for a receipt and ignores demo taps', (
    tester,
  ) async {
    _useLandscapePhone(tester);
    await _pump(tester, mode: ApiMode.live);

    expect(find.text('Scan receipt'), findsOneWidget);
    expect(find.textContaining('On device'), findsOneWidget);
    await _next(tester);
    expect(find.text('Scan receipt'), findsOneWidget);
  });

  testWidgets('overflowing lines collapse into "+N more"', (tester) async {
    _useLandscapePhone(tester);
    await _pump(
      tester,
      view: ChecklistView(
        orderNumber: '1050',
        lines: [
          _line(1, 'Cheeseburger', packed: 1),
          _line(2, 'French fries'),
          _line(3, 'Chicken nuggets'),
          _line(4, 'Apple pie'),
          _line(5, 'Coca-Cola'),
          _line(6, 'Ketchup', expected: 2),
        ],
        caption: 'Cheeseburger added',
      ),
    );

    // Hidden lines still count towards progress.
    expect(_progressText(tester), '1/7 packed');
    expect(find.text('French fries'), findsOneWidget);
    expect(find.text('Ketchup'), findsNothing);
    final more = tester.widget<Text>(find.byKey(const Key('more-lines')));
    final hidden = int.parse(RegExp(r'\d+').firstMatch(more.data!)![0]!);
    final shown = [
      'French fries',
      'Chicken nuggets',
      'Apple pie',
      'Coca-Cola',
    ].where((name) => find.text(name).evaluate().isNotEmpty).length;
    expect(shown + hidden, 5);
  });

  testWidgets('large orders use a continuous progress bar', (tester) async {
    _useLandscapePhone(tester);
    await _pump(
      tester,
      view: ChecklistView(
        orderNumber: '1051',
        lines: [_line(1, 'Water', expected: 20, packed: 5)],
        caption: 'Water added',
      ),
    );

    expect(_progressText(tester), '5/20 packed');
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('long names fit on a small phone without overflow', (
    tester,
  ) async {
    _useLandscapePhone(tester, size: const Size(667, 375));
    const long = ProductRef(
      'Double bacon cheeseburger with extra pickles',
      variant: 'Large',
      category: 'Burgers',
    );
    await _pump(
      tester,
      view: const AlertView.missing(
        progress: OrderProgress(orderNumber: '123456', packed: 4, expected: 9),
        product: long,
      ),
    );
    expect(find.text('MISSING ITEM'), findsOneWidget);

    await _pump(
      tester,
      view: const ChecklistView(
        orderNumber: '123456',
        lines: [ChecklistLine(lineId: 1, product: long, expected: 9)],
        caption: 'Double bacon cheeseburger with extra pickles in hand',
        inHand: long,
      ),
    );
    expect(find.text('REMAINING'), findsOneWidget);
  });

  test('category labels read as singular nouns', () {
    expect(categoryNoun('Drinks'), 'DRINK');
    expect(categoryNoun('Sauces'), 'SAUCE');
    expect(categoryNoun('Pizza'), 'PIZZA');
    expect(categoryNoun('Glass'), 'GLASS');
    expect(categoryNoun('Pastries'), 'PASTRY');
    expect(categoryNoun('Sandwiches'), 'SANDWICH');
    expect(categoryNoun(null), isNull);
  });

  test('demo script has one view per slide', () {
    expect(demoPackingScript, hasLength(11));
  });
}
