import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/features/catalog/add_product_dialog.dart';
import 'package:packcheck/features/catalog/catalog.dart';

import '../../support/package_photo.dart';

void main() {
  const front = (original: 'front.jpg', crop: 'front-crop.jpg');
  const side = (original: 'side.jpg', crop: 'side-crop.jpg');
  const top = (original: 'top.jpg', crop: 'top-crop.jpg');
  final preview = MemoryImage(img.encodeJpg(packagePhoto()));

  testWidgets('adding a product needs just a photo and a nonblank name', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = showDialog<ProductDraft>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => AddProductDialog(
        imageFor: (_) => preview,
        pickPhoto: (source) async =>
            source == ImageSource.camera ? null : front,
      ),
    );
    await tester.pumpAndSettle();

    bool canApply() => tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Apply'))
        .enabled;
    final name = find.byType(TextField);
    expect(name, findsOneWidget);
    expect(find.text('Product name'), findsOneWidget);
    expect(canApply(), isFalse);

    await tester.enterText(name, 'Juice');
    await tester.tap(find.text('Take'));
    await tester.pumpAndSettle();
    expect(canApply(), isFalse);

    await tester.enterText(name, '   ');
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(canApply(), isFalse);

    await tester.enterText(name, '  Apple juice  ');
    await tester.pump();
    expect(canApply(), isTrue);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    final product = await result;
    expect(product!.name, 'Apple juice');
    expect(product.photos, [front]);
  });

  testWidgets('an unsuitable photo is explained without losing other angles', (
    tester,
  ) async {
    final item = Product(name: 'Juice', photos: [front]);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = showDialog<ProductDraft>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => AddProductDialog(
        product: item,
        imageFor: (_) => preview,
        pickPhoto: (source) async {
          if (source == ImageSource.camera) {
            throw const FormatException('Too little detail.');
          }
          return side;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take'));
    await tester.pumpAndSettle();
    expect(find.text('Too little detail.'), findsOneWidget);
    expect(find.text('1 of 3 photos'), findsOneWidget);
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(find.text('Too little detail.'), findsNothing);
    await tester.tap(find.byTooltip('View photo 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect((await result)!.photos, [side]);
    expect(item.photos, [front]);
  });

  testWidgets('the limit bounds matching work and cancel discards removals', (
    tester,
  ) async {
    final item = Product(name: 'Juice', photos: [front, side, top]);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = showDialog<ProductDraft>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => AddProductDialog(
        product: item,
        imageFor: (_) => preview,
        pickPhoto: (_) async => null,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Choose'), findsNothing);
    await tester.tap(find.byTooltip('Remove photo'));
    await tester.pumpAndSettle();
    expect(find.text('Choose'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
    expect(item.photos, [front, side, top]);
  });

  testWidgets('applying preserves saved photos above the new limit', (
    tester,
  ) async {
    const back = (original: 'back.jpg', crop: 'back-crop.jpg');
    final item = Product(name: 'Juice', photos: [front, side, top, back]);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = showDialog<ProductDraft>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => AddProductDialog(
        product: item,
        imageFor: (_) => preview,
        pickPhoto: (_) async => null,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('View photo 4'), findsOneWidget);
    expect(find.text('Take'), findsNothing);
    expect(find.text('Choose'), findsNothing);
    expect(find.textContaining('You can add another angle'), findsNothing);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect((await result)!.photos, [front, side, top, back]);
  });

  testWidgets('auto-crop replaces an old view only in the draft', (
    tester,
  ) async {
    final item = Product(name: 'Juice', photo: 'old.jpg');
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = showDialog<ProductDraft>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => AddProductDialog(
        product: item,
        imageFor: (_) => preview,
        pickPhoto: (_) async => null,
        cropExisting: (photo) async {
          expect(photo.original, 'old.jpg');
          return front;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Auto-crop'));
    await tester.pumpAndSettle();
    expect(find.text('Auto-crop'), findsNothing);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect((await result)!.photos, [front]);
    expect(item.photo, 'old.jpg');
  });
}
