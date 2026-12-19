import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/features/home/home_screen.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('the home switch turns item names off and remembers it', (
    tester,
  ) async {
    final store = (await tester.runAsync(
      () => PackingStore.open(
        databaseFactoryFfi,
        inMemoryDatabasePath,
        Directory.systemTemp,
      ),
    ))!;
    addTearDown(() => tester.runAsync(store.db.close));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [storeProvider.overrideWith((_) async => store)],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    final toggle = find.byKey(const Key('announce-items'));
    // The switch is disabled until the saved choice has loaded.
    for (var i = 0; i < 50; i++) {
      if (tester.widget<SwitchListTile>(toggle).onChanged != null) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(tester.widget<SwitchListTile>(toggle).onChanged, isNotNull);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );

    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(await tester.runAsync(store.announceItems), isFalse);
  });
}
