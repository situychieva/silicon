import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/features/packing/application/providers.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/mobile_clip_matcher.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/packing_engine.dart';
import 'package:packcheck/features/packing/domain/packing_view.dart';
import 'package:packcheck/features/packing/ui/checklist_screen.dart';
import 'package:packcheck/features/packing/ui/live_screen.dart';
import 'package:packcheck/features/packing/ui/packing_parts.dart';
import 'package:packcheck/features/packing/ui/status_screen.dart';

import '../../support/bag_scene.dart';
import '../../support/mock_ocr.dart';

class _Matcher extends MobileClipMatcher {
  int? id;
  @override
  bool get ready => true;
  @override
  Future<void> prepare(PackingStore store, List<CatalogReference> refs) async {}
  @override
  Future<List<ClipHit>> shortlist(FrameBuffer frame, int rotation) async => [
    if (id != null) (id: id!, score: 1.0),
  ];
}

class _Store extends Fake implements PackingStore {
  @override
  Future<List<SavedOrder>> orders({required bool active}) async => [];
  @override
  Future<Set<String>> used() async => {};
  @override
  Future<List<CatalogReference>> references() async => [
    for (var i = 0; i <= 20; i++)
      CatalogReference(
        product: CatalogProduct(
          id: i + 1,
          name: i == 20 ? 'Cola 1 L' : 'Product ${String.fromCharCode(65 + i)}',
        ),
        crops: const ['photo.jpg'],
      ),
  ];

  @override
  Future<void> save(
    EngineSnapshot snapshot, {
    required bool uncertain,
    bool start = false,
  }) async {}
}

/// iPhone 15 in landscape: 852 × 393 pt.
void _useLandscapePhone(
  WidgetTester tester, {
  Size size = const Size(852, 393),
}) {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = size * 3;
  addTearDown(tester.view.reset);
}

/// Renders one packing view the way the live screen lays it out.
Future<void> _pumpView(WidgetTester tester, PackingView view) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LayoutBuilder(
          builder: (context, constraints) {
            final scale = packScaleFor(constraints.biggest);
            return switch (view) {
              ChecklistView() => Align(
                alignment: Alignment.bottomLeft,
                child: SizedBox(
                  width: 380 * scale,
                  child: ChecklistOverlay(view: view, scale: scale),
                ),
              ),
              AlertView() => StatusScreen.alert(view, scale: scale),
              _ => throw UnimplementedError('${view.runtimeType}'),
            };
          },
        ),
      ),
    ),
  );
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
  testWidgets('packing waits for a receipt in portrait', (tester) async {
    _useLandscapePhone(tester, size: const Size(393, 852));
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: LiveScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Scan receipt'), findsOneWidget);
    final panel = tester.getRect(find.byKey(const Key('scan-panel')));
    expect(panel.top, greaterThan(852 / 2));
  });

  testWidgets('packing waits for a receipt', (tester) async {
    _useLandscapePhone(tester);
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: LiveScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Scan receipt'), findsOneWidget);
    expect(find.byKey(const Key('scan-panel')), findsOneWidget);
  });

  testWidgets('Review can remove a packed unit before verification', (
    tester,
  ) async {
    _useLandscapePhone(tester, size: const Size(393, 852));
    const wake =
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      wake,
      (_) async => const StandardMessageCodec().encodeMessage([]),
    );
    final store = _Store();
    final session = PackingSession(store, (_) {})..ready = true;
    mockOcr((_) async => boxes(['1 x Burger', '1 x Fries']));
    await session.scan(() async => Uint8List(1));
    session.pause('Camera unavailable');
    session.finish();
    session.correct(
      session.checks.first.id,
      lineId: session.lines.first.lineId,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storeProvider.overrideWith((_) async => store),
          sessionProvider.overrideWith((_) => session),
        ],
        child: const MaterialApp(home: LiveScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove a packed item'));
    await tester.pumpAndSettle();
    expect(find.text('1 packed'), findsOneWidget);
    await tester.tap(find.text('Remove one'));
    await tester.pumpAndSettle();
    expect(find.text('Remove one'), findsNothing);
    expect(session.lines.first.packed, 0);
    await tester.tap(find.text('Keep packing'));
    await tester.pumpAndSettle();
    expect(_progressText(tester), '0/2 packed');
    await tester.pumpWidget(const SizedBox());
  });

  group('receipt frame', () {
    void expectRect(Rect actual, Rect expected) {
      for (final (a, e) in [
        (actual.left, expected.left),
        (actual.top, expected.top),
        (actual.width, expected.width),
        (actual.height, expected.height),
      ]) {
        expect(a, closeTo(e, 1e-9));
      }
    }

    test('matches the original 32% x 80% box when nothing is cropped', () {
      final g = receiptGuide(const Size(400, 300), 4 / 3);
      expectRect(g.inFrame, const Rect.fromLTWH(.34, .1, .32, .8));
    });

    test('stays inside the visible part of a cropped frame', () {
      // 4:3 camera filling a landscape iPhone: top and bottom are cut off.
      final g = receiptGuide(const Size(852, 393), 4 / 3);
      expect(g.onScreen.height, closeTo(.8 * 393, 1e-9));
      expect(g.onScreen.center.dx, closeTo(426, 1e-9));
      final hidden = (639 - 393) / 2 / 639;
      expect(g.inFrame.top, greaterThan(hidden));
      expect(g.inFrame.bottom, lessThan(1 - hidden));
      expect(g.inFrame.center.dx, closeTo(.5, 1e-9));
      expect(g.inFrame.center.dy, closeTo(.5, 1e-9));
    });
  });

  test('portrait keeps the receipt shape and stays on screen', () {
    const screen = Size(393, 852);
    final landscape = receiptGuide(const Size(852, 393), 16 / 9).onScreen;
    final g = receiptGuide(
      screen,
      9 / 16,
      area: const Rect.fromLTRB(0, 120, 393, 700),
    );
    expect(
      g.onScreen.width / g.onScreen.height,
      closeTo(landscape.width / landscape.height, 1e-9),
    );
    expect(g.onScreen.width, closeTo(.8 * 393, 1e-9));
    expect(g.onScreen.center.dy, closeTo(410, 1e-9));
    expect(g.inFrame.left, greaterThanOrEqualTo(0));
    expect(g.inFrame.right, lessThanOrEqualTo(1));
    expect(g.inFrame.top, greaterThan(120 / 852));
    expect(g.inFrame.bottom, lessThan(700 / 852));
  });

  testWidgets('checklist counts and captions are read-only', (tester) async {
    _useLandscapePhone(tester);
    final view = ChecklistView(
      orderNumber: '141',
      lines: [_line(1, 'Burger', expected: 2, packed: 1)],
      caption: 'Burger added',
    );
    await _pumpView(tester, view);
    expect(find.text('Burger added'), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
    expect(find.byIcon(Icons.add_task), findsNothing);
    expect(find.byType(InkWell), findsNothing);
  });

  testWidgets('recognition replaces the caption on the first frame', (
    tester,
  ) async {
    Widget checklist(String caption) => MaterialApp(
      home: Scaffold(
        body: ChecklistOverlay(
          scale: 1,
          view: ChecklistView(
            orderNumber: '141',
            lines: [_line(1, 'Burger')],
            caption: caption,
          ),
        ),
      ),
    );
    await tester.pumpWidget(checklist('Show one item at a time'));
    await tester.pumpWidget(checklist('Product detected · Burger'));
    expect(find.text('Show one item at a time'), findsNothing);
    expect(find.text('Product detected · Burger'), findsOneWidget);
  });

  testWidgets('portrait shows the wrong product alert', (tester) async {
    _useLandscapePhone(tester, size: const Size(393, 852));
    await _pumpView(
      tester,
      const AlertView.wrong(
        progress: OrderProgress(orderNumber: '1052', packed: 1, expected: 4),
        product: ProductRef(
          'Double bacon cheeseburger with extra pickles',
          category: 'Burgers',
        ),
        expected: ProductRef('French fries'),
      ),
    );
    expect(find.text('WRONG BURGER'), findsOneWidget);
  });

  for (final size in [
    const Size(852, 393),
    const Size(393, 852),
    const Size(667, 375),
  ]) {
    testWidgets('pack hidden items with the full-screen camera at $size', (
      tester,
    ) async {
      _useLandscapePhone(tester, size: size);
      if (size.width == 852) {
        tester.view.padding = const FakeViewPadding(
          left: 177,
          right: 177,
          bottom: 63,
        );
      }
      const wake =
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
      tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        wake,
        (_) async => const StandardMessageCodec().encodeMessage([]),
      );
      final store = _Store();
      final matcher = _Matcher();
      final session = PackingSession(store, (_) {}, mobileClip: matcher);
      await session.load();
      mockOcr(
        (_) async => [
          for (var i = 0; i < 20; i++)
            box('1 x Product ${String.fromCharCode(65 + i)}', .05 + .04 * i),
          box('2 x Cola 1 L', .85),
          box('Items: 23', .90),
        ],
      );
      await session.scan(() async => Uint8List(1));
      session.pause('Camera unavailable');
      // Feed camera samples between pumps without starting a real camera.
      var at = DateTime.now();
      Future<void> show(String label) async {
        session.resume();
        matcher.id = session.lines
            .where((l) => l.label == label)
            .firstOrNull
            ?.productId;
        const image = FrameBuffer(
          width: 1,
          height: 1,
          format: FrameFormat.bgra8888,
          planes: [],
        );
        for (final pose
            in label.isEmpty
                ? [Pose.empty]
                : [Pose.held, Pose.held, ...entry]) {
          at = at.add(const Duration(milliseconds: 100));
          final match = pose == Pose.held
              ? await session.cameraPackage(image, 0, at)
              : null;
          session.observeBag(scene(at, pose), match: match);
        }
        if (session.active) session.pause('Camera unavailable');
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storeProvider.overrideWith((_) async => store),
            sessionProvider.overrideWith((_) => session),
          ],
          child: const MaterialApp(home: LiveScreen()),
        ),
      );
      await tester.pumpAndSettle();
      const warning = '22 of 23 items read · Check receipt';
      final sheet = find.byType(RemainingItemsSheet);
      final cola = find.widgetWithText(ListTile, 'Cola 1 L');
      for (var i = 0; i < 2; i++) {
        expect(tester.getSize(find.byKey(const Key('full-camera'))), size);
        expect(find.byType(ChecklistOverlay), findsOneWidget);
        expect(find.byKey(const Key('toggle-full-camera')), findsNothing);
        expect(find.text(warning), findsOneWidget);
        expect(find.byTooltip('Home').hitTestable(), findsOneWidget);
        expect(find.text(warning).hitTestable(), findsOneWidget);
        expect(find.text('Cola 1 L'), findsNothing);
        await tester.tap(find.byKey(const Key('more-lines')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: sheet, matching: find.text(warning)),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          cola,
          200,
          scrollable: find.descendant(
            of: sheet,
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<ListTile>(cola).onTap, isNull);
        if (i == 1) {
          at = at.add(const Duration(seconds: 3));
          await show('');
        }
        await show('Cola 1 L');
        await tester.pumpAndSettle();
        expect(session.lines.last.packed, i + 1);
        if (i == 0) {
          expect(
            find.descendant(of: cola, matching: find.text('1/2')),
            findsOneWidget,
          );
          await tester.tap(find.byTooltip('Close checklist'));
          await tester.pumpAndSettle();
          expect(_progressText(tester), '1/22 packed');
        }
      }
      expect(cola, findsNothing);
      for (final line in session.lines.take(19)) {
        await show(line.label);
      }
      await tester.pumpAndSettle();
      await show('Product T');
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(find.text('Order verified'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final size in [const Size(852, 393), const Size(393, 852)]) {
    testWidgets('full camera card keeps the camera visible at $size', (
      tester,
    ) async {
      _useLandscapePhone(tester, size: size);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Align(
              alignment: Alignment.bottomLeft,
              child: SizedBox(
                width: isPortrait(size) ? size.width : 380,
                child: ChecklistOverlay(
                  scale: packScaleFor(size),
                  view: ChecklistView(
                    orderNumber: '1053',
                    lines: [
                      _line(1, 'Cheeseburger', packed: 1),
                      _line(2, 'French fries'),
                      _line(3, 'Chicken nuggets'),
                      _line(4, 'Apple pie'),
                      _line(5, 'Coca-Cola', expected: 2),
                    ],
                    caption: 'Cheeseburger added',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(_progressText(tester), '1/6 packed');
      expect(find.text('French fries'), findsOneWidget);
      expect(find.text('Apple pie'), findsOneWidget);
      expect(find.text('Coca-Cola'), findsNothing);
      expect(find.text('+1 more'), findsOneWidget);
      expect(find.text('Cheeseburger added'), findsOneWidget);
      final card = tester.getRect(find.byType(ChecklistOverlay));
      // Most of the camera stays visible.
      expect(card.width * card.height, lessThan(size.width * size.height / 3));
    });
  }

  testWidgets('overflowing lines collapse into "+N more"', (tester) async {
    _useLandscapePhone(tester);
    await _pumpView(
      tester,
      ChecklistView(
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
    await _pumpView(
      tester,
      ChecklistView(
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
    await _pumpView(
      tester,
      const AlertView.missing(
        progress: OrderProgress(orderNumber: '123456', packed: 4, expected: 9),
        product: long,
      ),
    );
    expect(find.text('MISSING ITEM'), findsOneWidget);

    await _pumpView(
      tester,
      const ChecklistView(
        orderNumber: '123456',
        lines: [ChecklistLine(lineId: 1, product: long, expected: 9)],
        caption: 'Double bacon cheeseburger with extra pickles in hand',
      ),
    );
    expect(find.text(long.displayName), findsOneWidget);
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

  test('category labels read as singular nouns', () {
    expect(categoryNoun('Drinks'), 'DRINK');
    expect(categoryNoun('Sauces'), 'SAUCE');
    expect(categoryNoun('Pizza'), 'PIZZA');
    expect(categoryNoun('Glass'), 'GLASS');
    expect(categoryNoun('Pastries'), 'PASTRY');
    expect(categoryNoun('Sandwiches'), 'SANDWICH');
    expect(categoryNoun(null), isNull);
  });
}
