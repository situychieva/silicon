import 'package:flutter/foundation.dart';

/// Everything the landscape packing screen can show, one class per screen in
/// the packing design (`PackCheck-Demo.pdf`).
///
/// The UI renders these and nothing else. Fake mode replays a scripted demo
/// (`demoPackingScript`). Live mode will build them from the server's
/// WebSocket snapshots (`contracts/ws-packing.md`), so the screen never counts
/// items itself.
@immutable
sealed class PackingView {
  const PackingView();
}

/// No active order. The camera looks for a receipt, or one is being read.
final class ScanView extends PackingView {
  /// Waiting for a receipt. [afterOrder] is true once an order has been
  /// verified in this session, and changes the copy to "Next order".
  const ScanView.searching({this.afterOrder = false})
    : reading = false,
      receipt = null;

  /// A receipt photo was taken and the backend is reading it.
  const ScanView.reading({this.receipt}) : reading = true, afterOrder = false;

  final bool reading;
  final bool afterOrder;

  /// What the camera sees. Only the fake demo draws it, live mode shows the
  /// camera preview instead.
  final ReceiptPreview? receipt;
}

/// The active order's checklist next to the bag camera.
final class ChecklistView extends PackingView {
  const ChecklistView({
    required this.orderNumber,
    required this.lines,
    required this.caption,
    this.inHand,
  });

  final String orderNumber;

  /// Every order line in receipt order, including completed ones.
  final List<ChecklistLine> lines;

  /// Status line under the checklist, for example "Cheeseburger added".
  final String caption;

  /// Product recognized in the packer's hand but not yet in the bag.
  final ProductRef? inHand;

  OrderProgress get progress => OrderProgress.ofLines(orderNumber, lines);

  /// Unfinished lines in receipt order. Completed lines drop off.
  List<ChecklistLine> get remaining => [
    for (final line in lines)
      if (!line.done) line,
  ];

  /// One entry per packed unit, used to draw the bag.
  List<ProductRef> get packedUnits => [
    for (final line in lines)
      for (var i = 0; i < line.packed; i++) line.product,
  ];
}

enum AlertKind {
  /// A product that is not on the order is going into the bag.
  wrong,

  /// One more unit than the order needs.
  extra,

  /// The packer paused with an item still missing.
  missing,
}

/// Full-screen alert. It covers the checklist until it is resolved.
final class AlertView extends PackingView {
  const AlertView.wrong({
    required this.progress,
    required this.product,
    required ProductRef this.expected,
  }) : kind = AlertKind.wrong;

  const AlertView.extra({required this.progress, required this.product})
    : kind = AlertKind.extra,
      expected = null;

  const AlertView.missing({required this.progress, required this.product})
    : kind = AlertKind.missing,
      expected = null;

  final AlertKind kind;
  final OrderProgress progress;

  /// The product the alert is about: the wrong or extra one, or the missing
  /// one.
  final ProductRef product;

  /// For [AlertKind.wrong], what the order needs instead.
  final ProductRef? expected;
}

/// Every item is in the bag and the backend is reviewing the last frames.
final class FinalCheckView extends PackingView {
  const FinalCheckView({required this.progress});

  final OrderProgress progress;
}

/// The order matches the receipt. The packer can seal the bag.
final class VerifiedView extends PackingView {
  const VerifiedView({required this.progress});

  final OrderProgress progress;
}

@immutable
class OrderProgress {
  const OrderProgress({
    required this.orderNumber,
    required this.packed,
    required this.expected,
  });

  factory OrderProgress.ofLines(String orderNumber, List<ChecklistLine> lines) {
    var packed = 0;
    var expected = 0;
    for (final line in lines) {
      packed += line.packed.clamp(0, line.expected);
      expected += line.expected;
    }
    return OrderProgress(
      orderNumber: orderNumber,
      packed: packed,
      expected: expected,
    );
  }

  final String orderNumber;

  /// Units packed and expected across the whole order, including lines hidden
  /// under "+N more".
  final int packed;
  final int expected;
}

@immutable
class ChecklistLine {
  const ChecklistLine({
    required this.lineId,
    required this.product,
    required this.expected,
    this.packed = 0,
  });

  /// Stable across snapshots and reconnects. Rows are keyed by it.
  final int lineId;
  final ProductRef product;
  final int expected;
  final int packed;

  bool get done => packed >= expected;

  ChecklistLine copyWith({int? packed}) => ChecklistLine(
    lineId: lineId,
    product: product,
    expected: expected,
    packed: packed ?? this.packed,
  );
}

@immutable
class ProductRef {
  const ProductRef(this.name, {this.variant, this.category, this.imageUrl});

  /// Name as printed on the receipt or saved in the catalog.
  final String name;

  /// Size or flavor, for example "0.5 L". Shown next to the name.
  final String? variant;

  /// Catalog category such as "Drinks". Null for off-catalog items.
  final String? category;

  /// Packaging photo. Null for off-catalog items, which show a placeholder.
  ///
  /// Absolute. The backend sends paths such as `/media/products/7/thumb.jpg`,
  /// so resolve them with `Env.resolve` when building views.
  final Uri? imageUrl;

  String get displayName => variant == null ? name : '$name $variant';
}

@immutable
class ReceiptPreview {
  const ReceiptPreview({
    required this.merchantName,
    required this.orderNumber,
    required this.lines,
  });

  final String merchantName;
  final String orderNumber;
  final List<(String name, int quantity)> lines;
}
