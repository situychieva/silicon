import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/app/app.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:sqflite/sqflite.dart';

class _Picker extends ImagePickerPlatform {
  _Picker(this.photo);
  final XFile photo;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => photo;

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => [photo, photo];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Local menu import, packing and history', (tester) async {
    final root = await Directory.systemTemp.createTemp('manual_order');
    addTearDown(() => root.delete(recursive: true));
    final label = img.Image(width: 900, height: 300);
    img.fill(label, color: img.ColorRgb8(255, 255, 255));
    img.drawString(
      label,
      'Test burger',
      font: img.arial48,
      x: 180,
      y: 110,
      color: img.ColorRgb8(0, 0, 0),
    );
    final jpeg = img.encodeJpg(label);
    final file = await File('${root.path}/burger.jpg').writeAsBytes(jpeg);
    final original = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _Picker(XFile(file.path));
    addTearDown(() => ImagePickerPlatform.instance = original);
    final store = await PackingStore.open(
      databaseFactory,
      inMemoryDatabasePath,
      root,
    );
    addTearDown(store.db.close);
    expect(await store.products(), isEmpty);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [storeProvider.overrideWith((ref) async => store)],
        child: const PackCheckApp(),
      ),
    );
    Future<void> waitFor(String text) async {
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (find.text(text).evaluate().isNotEmpty) {
          await tester.pumpAndSettle();
          return;
        }
      }
      fail('Missing $text');
    }

    Future<void> tap(String label) async {
      await waitFor(label);
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Restaurant & menu');
    await tap('Add');
    await tester.enterText(find.byKey(const Key('product-name')), 'Burger');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tap('Choose');
    await tap('Apply');
    await tap('Save');
    await waitFor('Start packing');
    expect(await store.merchant(), isEmpty);
    expect((await store.products()).single.name, 'Burger');
    // No packing session has opened yet. Saving a new angle should already
    // have started indexing in the research build only.
    if (const bool.fromEnvironment('MOBILECLIP')) {
      for (var attempt = 0; attempt < 200; attempt++) {
        if ((await store.db.query('package_embeddings')).isNotEmpty) break;
        await tester.pump(const Duration(milliseconds: 100));
      }
      final row = (await store.db.query('package_embeddings')).single;
      expect(row['vectors'], hasLength(512 * 4));
    } else {
      expect(await store.db.query('package_embeddings'), isEmpty);
    }
    await tap('Restaurant & menu');
    await waitFor('Burger');
    await tester.tap(find.byTooltip('Manage packaging photos'));
    await tester.pumpAndSettle();
    await tap('Take');
    await tap('Choose');
    expect(find.byTooltip('View photo 3'), findsOneWidget);
    expect(find.text('Take'), findsNothing);
    expect(find.text('Choose'), findsNothing);
    await tap('Apply');
    await waitFor('3 photos');
    await tester.enterText(find.byType(TextField), 'Test kitchen');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tap('Burger');
    await tester.enterText(find.byType(TextFormField).first, 'Test burger');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tap('Apply');
    // Two pages with the same name merge into the existing local product.
    await tap('Gallery');
    await tap('Read on device');
    await waitFor('Check the scanned name, size and price');
    await tap('Test burger');
    await tap('Apply');
    await tap('Save');
    await tap('Start packing');
    expect(await store.merchant(), 'Test kitchen');
    final product = (await store.products()).single;
    expect(product.name, 'Test burger');
    expect(product.category, isNull);
    expect(product.variant, isNull);
    expect(product.price, isNull);
    expect(product.photos, hasLength(3));
    expect(product.photos.map((view) => view.original).toSet(), hasLength(3));
    expect(product.photos.map((view) => view.crop).toSet(), hasLength(3));
    for (final view in product.photos) {
      expect(await store.photo(view.original), jpeg);
      final crop = img.decodeJpg(await store.photo(view.crop))!;
      expect(crop.width, crop.height);
      expect(crop.width, lessThan(label.width));
    }
    expect((await store.references()).single.crops, hasLength(3));
    await tap('Manual order');
    await tester.enterText(find.byType(TextField), '1042');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add).first);
    await tester.tap(find.byIcon(Icons.add).first);
    await tap('Start order');
    await waitFor('0/2 packed');
    final camera = find.byKey(const Key('full-camera'));
    expect(camera, findsOneWidget);
    expect(
      find.descendant(of: camera, matching: find.byType(Image)),
      findsOneWidget,
    );
    expect(find.text('0/2'), findsOneWidget);
    // Use the exception review on a simulator without a live camera.
    expect(find.byIcon(Icons.add_task), findsNothing);
    await tap('Review');
    await tap('Test burger');
    await waitFor('1/2 packed');
    expect(camera, findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
    await tap('Review');
    await tap('Test burger');
    await waitFor('Order verified');
    await tester.tap(find.byIcon(Icons.close));

    await tap('Order history');
    await waitFor('Order #1042  ·  2 items');
    expect((await store.orders(active: false)).single.snapshot.packedUnits, 2);
  });
}
