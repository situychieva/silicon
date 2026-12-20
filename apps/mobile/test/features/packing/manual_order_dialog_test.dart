import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/app/theme.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/ui/manual_order_dialog.dart';

void main() {
  testWidgets(
    'adding items first enables Start order as soon as the number appears',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(812, 375);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(theme: buildTheme(), home: const Scaffold()),
      );
      final result = showDialog<(String, Map<int, int>)>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => const ManualOrderDialog(
          products: [CatalogProduct(id: 7, name: 'Burger')],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add));
      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      expect(find.text('Enter an order number.'), findsOneWidget);

      final number = find.byType(TextField);
      await tester.showKeyboard(number);
      tester.view.viewInsets = const FakeViewPadding(bottom: 224);
      await tester.pumpAndSettle();
      // A controller change can update the field without firing onChanged.
      tester.widget<EditableText>(find.byType(EditableText)).controller.text =
          ' 1042 ';
      await tester.pumpAndSettle();
      expect(find.text('2 items'), findsOneWidget);
      await tester.tap(find.text('Start order'));
      await tester.pumpAndSettle();
      expect(find.byType(ManualOrderDialog), findsNothing);
      final order = await result;
      expect(order!.$1, '1042');
      expect(order.$2, {7: 2});
    },
  );

  testWidgets('manual order keeps the number visible while choosing items', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = showDialog<(String, Map<int, int>)>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => ManualOrderDialog(
        products: [
          for (var i = 1; i <= 30; i++) CatalogProduct(id: i, name: 'Item $i'),
        ],
      ),
    );
    await tester.pumpAndSettle();

    bool canStart() => tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Start order'))
        .enabled;
    final number = find.byType(TextField);
    expect(canStart(), isFalse);
    await tester.enterText(number, ' 1042 ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(canStart(), isFalse);

    await tester.scrollUntilVisible(
      find.text('Item 30'),
      250,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(' 1042 ').hitTestable(), findsOneWidget);

    final last = find.widgetWithText(ListTile, 'Item 30');
    Future<void> change(IconData icon) async {
      await tester.tap(find.descendant(of: last, matching: find.byIcon(icon)));
      await tester.pump();
    }

    await change(Icons.add);
    expect(canStart(), isTrue);
    await change(Icons.remove);
    expect(canStart(), isFalse);
    await change(Icons.add);
    await tester.enterText(number, '   ');
    await tester.pump();
    expect(canStart(), isFalse);
    await tester.enterText(number, ' 1043 ');
    await tester.pump();
    expect(canStart(), isTrue);
    await tester.tap(find.text('Start order'));
    await tester.pumpAndSettle();
    final order = await result;
    expect(order!.$1, '1043');
    expect(order.$2, {30: 1});
  });
}
