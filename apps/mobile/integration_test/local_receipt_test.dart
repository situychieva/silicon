import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:packcheck/features/catalog/local_menu_reader.dart';
import 'package:packcheck/features/packing/domain/engine/label_matching.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/receipt.dart';
import 'package:packcheck/features/vision/data/local_ocr.dart';
import 'package:packcheck/features/vision/data/local_receipt_reader.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Native OCR starts an order from readable items', (tester) async {
    final paper = img.Image(width: 1300, height: 850);
    img.fill(paper, color: img.ColorRgb8(255, 255, 255));
    const rows = [
      'Cheeseburger',
      'French fries',
      '???',
      'Chicken nuggets',
      'Apple pie',
      'Coca-Cola 500 ml',
      'Items: 6',
    ];
    for (final (index, text) in rows.indexed) {
      if (index < rows.length - 1) {
        img.drawString(
          paper,
          '1',
          font: img.arial48,
          x: 920,
          y: 100 + index * 90,
          color: img.ColorRgb8(0, 0, 0),
        );
      }
      img.drawString(
        paper,
        text,
        font: img.arial48,
        x: 360,
        y: 100 + index * 90,
        color: img.ColorRgb8(0, 0, 0),
      );
    }
    const cola = CatalogProduct(id: 7, name: 'Coca-Cola', variant: '0.5 L');
    final read = await readLocalReceipt(
      jpeg: img.encodeJpg(paper),
      catalog: const [cola],
    );
    final order = validateReceipt(
      read,
      catalog: const {7: cola},
      usedNumbers: {},
    );
    if (order is OrderRejected) fail(order.detail);
    order as OrderAccepted;
    expect(order.orderNumber, isNotEmpty);
    expect(order.totalUnits, 5);
    expect(order.receiptWarning, '5 of 6 items read · Check receipt');
    expect(order.lines.first.name, 'Cheeseburger');
    expect(order.lines.last.productId, cola.id);
  });

  testWidgets('Native OCR reads a menu price and a matching package label', (
    tester,
  ) async {
    final paper = img.Image(width: 1200, height: 400);
    img.fill(paper, color: img.ColorRgb8(255, 255, 255));
    void printLine(String line) {
      img.drawString(
        paper,
        line,
        font: img.arial48,
        x: 180,
        y: 175,
        color: img.ColorRgb8(0, 0, 0),
      );
    }

    printLine('Double Cheeseburger 25000');
    final drafts = await readLocalMenu([img.encodeJpg(paper)]);
    expect(drafts.single.name, 'Double Cheeseburger');
    expect(drafts.single.price, 25000);
    expect(drafts.single.needsReview, isTrue);
    img.fill(paper, color: img.ColorRgb8(255, 255, 255));
    printLine('Cheeseburger');
    final rows = await readTextRows(img.encodeJpg(paper));
    final line = OrderLine(
      lineId: 1,
      productId: null,
      name: drafts.single.name,
      expected: 1,
    );
    expect(matchVisibleLabel(rows, [], [line]), (
      caption: 'Show full label · Double Cheeseburger',
      lineId: null,
      exactLabel: null,
    ));
  });
}
