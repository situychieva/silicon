import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/app/app.dart';
import 'package:packcheck/app/env.dart';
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
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('No-key manual order, confirmation and history', (tester) async {
    final root = await Directory.systemTemp.createTemp('manual_order');
    addTearDown(() => root.delete(recursive: true));
    final jpeg = img.encodeJpg(img.Image(width: 32, height: 32));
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
        overrides: [
          envProvider.overrideWithValue(
            Env(apiBaseUrl: Uri.parse('http://localhost:8000')),
          ),
          storeProvider.overrideWith((ref) async => store),
        ],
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
    await tap('Restaurant & menu');
    await waitFor('Burger');
    await tester.enterText(find.byType(TextField), 'Test kitchen');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tap('Burger');
    await tester.enterText(find.byType(TextFormField).first, 'Test burger');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tap('Apply');
    await tap('Save');
    await tap('Start packing');
    expect(await store.merchant(), 'Test kitchen');
    final product = (await store.products()).single;
    expect(product.name, 'Test burger');
    expect(product.category, isNull);
    expect(product.variant, isNull);
    expect(product.price, isNull);
    expect(await store.photo(product.photo!), jpeg);
    await tap('Manual order');
    await tester.enterText(find.byType(TextField), '1042');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add).first);
    await tap('Start order');
    await waitFor('REMAINING');
    await tester.tap(find.byKey(const Key('toggle-full-camera')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('full-camera')), findsOneWidget);
    expect(find.text('0/1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('toggle-full-camera')));
    await tester.pumpAndSettle();
    expect(find.text('REMAINING'), findsOneWidget);
    await tap('Finish');
    await tap('Test burger');
    await waitFor('Order verified');
    await tester.tap(find.byIcon(Icons.close));
    await tap('Order history');
    await waitFor('Order #1042  ·  1 item');
    expect((await store.orders(active: false)).single.snapshot.packedUnits, 1);
  });
}
