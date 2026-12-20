import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/features/catalog/add_product_dialog.dart';
import 'package:packcheck/features/catalog/catalog.dart';

import '../../support/package_photo.dart';

void main() {
  const front = (original: 'front.jpg', crop: 'front-crop.jpg');
  const full = (original: 'front.jpg', crop: 'front.jpg');
  const side = (original: 'side.jpg', crop: 'side-crop.jpg');
  const top = (original: 'top.jpg', crop: 'top-crop.jpg');
  final preview = MemoryImage(img.encodeJpg(packagePhoto()));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('an original needs only a nonblank name to add', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = showDialog<ProductDraft>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => AddProductDialog(
        firstPhotos: const [full],
        imageFor: (_) => preview,
        pickPhoto: () async => null,
      ),
    );
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, 'Add to inventory');
    final name = find.byType(TextField);
    expect(find.text('Using original photo'), findsOneWidget);
    expect(find.text('Auto-crop'), findsNothing);
    expect(tester.widget<FilledButton>(button).enabled, isFalse);
    await tester.enterText(name, '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(button).enabled, isFalse);
    await tester.enterText(name, '  Apple juice  ');
    await tester.pump();
    await tap(tester, find.text('Retake'));
    await tap(tester, button);
    final product = await result;
    expect(product!.name, 'Apple juice');
    expect(product.photos, [full]);
  });

  testWidgets(
    'the crop and original are reversible before adding another angle',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final result = showDialog<ProductDraft>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => AddProductDialog(
          firstPhotos: const [front],
          imageFor: (_) => preview,
          pickPhoto: () async => side,
          useOriginal: (_) => full,
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Juice');
      await tap(tester, find.text('Use original'));
      expect(find.text('Using original photo'), findsOneWidget);
      await tap(tester, find.text('Use crop'));
      expect(find.text('Auto-cropped photo'), findsOneWidget);
      await tap(tester, find.text('Add angle'));
      await tap(tester, find.byTooltip('View photo 1'));
      await tap(tester, find.text('Use original'));
      await tap(tester, find.text('Add to inventory'));
      expect((await result)!.photos, [full, side]);
    },
  );

  testWidgets(
    'rotation starts with all ten photos and allows an in-place retake',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final photos = [
        for (var i = 1; i <= 10; i++) (original: '$i.jpg', crop: 'crop-$i.jpg'),
      ];
      int attempts = 0;
      final result = showDialog<ProductDraft>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => AddProductDialog(
          firstPhotos: photos,
          imageFor: (_) => preview,
          pickPhoto: () async {
            if (attempts++ == 0) throw const FormatException();
            return full;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add angle'), findsNothing);
      await tester.enterText(find.byType(TextField), 'Juice');
      await tap(tester, find.byTooltip('View photo 10'));
      await tap(tester, find.text('Retake'));
      expect(find.textContaining('Could not read'), findsOneWidget);
      expect(find.byTooltip('View photo 10'), findsOneWidget);
      await tap(tester, find.text('Retake'));
      expect(find.text('Using original photo'), findsOneWidget);
      await tap(tester, find.text('Add to inventory'));
      expect((await result)!.photos, [...photos.take(9), full]);
    },
  );

  testWidgets('cancel discards removals and re-cropping of an existing photo', (
    tester,
  ) async {
    final item = Product(name: 'Juice', photos: [full, side, top]);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = showDialog<ProductDraft>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => AddProductDialog(
        product: item,
        imageFor: (_) => preview,
        pickPhoto: () async => null,
        cropExisting: (_) async => front,
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Auto-crop'));
    expect(find.text('Auto-crop'), findsNothing);
    await tap(tester, find.byTooltip('Remove photo'));
    expect(find.text('Add angle'), findsOneWidget);
    await tap(tester, find.byType(CloseButton));
    expect(await result, isNull);
    expect(item.photos, [full, side, top]);
  });
}
