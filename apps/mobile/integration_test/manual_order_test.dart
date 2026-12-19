import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/app/app.dart';
import 'package:packcheck/app/env.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('No-key manual order, confirmation and history', (tester) async {
    final store = await PackingStore.open(
      databaseFactory,
      inMemoryDatabasePath,
      Directory.systemTemp,
    );
    addTearDown(store.db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          envProvider.overrideWithValue(
            Env(
              apiMode: ApiMode.live,
              apiBaseUrl: Uri.parse('http://localhost:8000'),
            ),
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
    await waitFor('Cheeseburger');
    await tester.enterText(find.byType(TextField), 'Test kitchen');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tap('Cheeseburger');
    await tester.enterText(find.byType(TextFormField).first, 'Test burger');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tap('Apply');
    await tap('Save');
    await tap('Start packing');
    expect(await store.merchant(), 'Test kitchen');
    await tap('Manual order');
    await tester.enterText(find.byType(TextField), '1042');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add).first);
    await tap('Start order');
    await waitFor('REMAINING');
    await tap('Finish');
    await tap('Test burger');
    await waitFor('Order verified');
    await tester.tap(find.byIcon(Icons.close));
    await tap('Order history');
    await waitFor('Order #1042  ·  1 item');
    expect((await store.orders(active: false)).single.snapshot.packedUnits, 1);
  });
}
