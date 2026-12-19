import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/env.dart';
import '../domain/packing_view.dart';

const _cheeseburger = ProductRef('Cheeseburger', category: 'Burgers');
const _fries = ProductRef('French fries', category: 'Sides');
const _cola = ProductRef('Coca-Cola', category: 'Drinks');
const _sprite = ProductRef('Sprite', category: 'Drinks');

const _order = '1042';

List<ChecklistLine> _lines({
  int cheeseburger = 0,
  int fries = 0,
  int cola = 0,
}) => [
  ChecklistLine(
    lineId: 11,
    product: _cheeseburger,
    expected: 1,
    packed: cheeseburger,
  ),
  ChecklistLine(lineId: 12, product: _fries, expected: 1, packed: fries),
  ChecklistLine(lineId: 13, product: _cola, expected: 1, packed: cola),
];

OrderProgress _progress(int packed) =>
    OrderProgress(orderNumber: _order, packed: packed, expected: 3);

/// The hands-free packing demo, one entry per slide of `PackCheck-Demo.pdf`.
final List<PackingView> demoPackingScript = [
  // 01: the receipt is beside the bag and is being read.
  const ScanView.reading(
    receipt: ReceiptPreview(
      merchantName: 'Burger House',
      orderNumber: _order,
      lines: [('Cheeseburger', 1), ('French fries', 1), ('Coca-Cola', 1)],
    ),
  ),
  // 02: the checklist is built from the receipt.
  ChecklistView(orderNumber: _order, lines: _lines(), caption: 'Ready to pack'),
  // 03: the cheeseburger is recognized in hand. The count stays at zero.
  ChecklistView(
    orderNumber: _order,
    lines: _lines(),
    caption: 'Cheeseburger in hand',
    inHand: _cheeseburger,
  ),
  // 04: the cheeseburger goes into the bag.
  ChecklistView(
    orderNumber: _order,
    lines: _lines(cheeseburger: 1),
    caption: 'Cheeseburger added',
  ),
  // 05: Sprite approaches the bag.
  AlertView.wrong(progress: _progress(1), product: _sprite, expected: _cola),
  // 06: Sprite is set aside and the alert clears.
  ChecklistView(
    orderNumber: _order,
    lines: _lines(cheeseburger: 1),
    caption: 'Sprite set aside',
  ),
  // 07: Coca-Cola goes in.
  ChecklistView(
    orderNumber: _order,
    lines: _lines(cheeseburger: 1, cola: 1),
    caption: 'Coca-Cola added',
  ),
  // 08: after a pause, the fries are still missing.
  AlertView.missing(progress: _progress(2), product: _fries),
  // 09: the fries go in and the last frames are reviewed.
  FinalCheckView(progress: _progress(3)),
  // 10: the order matches the receipt.
  VerifiedView(progress: _progress(3)),
  // 11: waiting for the next receipt.
  const ScanView.searching(afterOrder: true),
];

/// Current slide of the fake demo. Tap the right side of the packing screen
/// to go forward and the left side to go back.
class DemoStepController extends Notifier<int> {
  @override
  int build() => 0;

  void next() => state = (state + 1) % demoPackingScript.length;

  void previous() =>
      state = (state - 1 + demoPackingScript.length) % demoPackingScript.length;
}

/// Auto-disposed, so the demo restarts at slide 01 each time packing mode
/// opens.
final demoStepProvider = NotifierProvider.autoDispose<DemoStepController, int>(
  DemoStepController.new,
);

/// What the packing screen shows right now.
///
/// Live mode waits for a receipt until the WebSocket client (mobile plan items
/// 9 to 12) replaces this with views built from server snapshots.
final packingViewProvider = Provider.autoDispose<PackingView>((ref) {
  return switch (ref.watch(envProvider).apiMode) {
    ApiMode.fake => demoPackingScript[ref.watch(demoStepProvider)],
    ApiMode.live => const ScanView.searching(),
  };
});
