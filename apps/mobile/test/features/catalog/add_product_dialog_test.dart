import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/features/catalog/add_product_dialog.dart';

void main() {
  testWidgets('adding a product needs just a photo and a nonblank name', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('add_product');
    addTearDown(() => root.deleteSync(recursive: true));
    final photo = File('${root.path}/photo.jpg')
      ..writeAsBytesSync(img.encodeJpg(img.Image(width: 16, height: 16)));

    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final result = showDialog<NewProduct>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => AddProductDialog(
        actionLabel: 'Apply',
        pickPhoto: (source) async =>
            source == ImageSource.camera ? null : XFile(photo.path),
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
    expect(product.photo.path, photo.path);
  });
}
