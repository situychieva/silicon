/// Order, line and discrepancy types for the v0 packing engine.
///
/// Pure Dart: no Flutter, storage or HTTP imports anywhere under
/// `features/packing/domain/`.
library;

/// A catalog product as the engine and the vision prompts see it.
class CatalogProduct {
  const CatalogProduct({required this.id, required this.name, this.variant});

  final int id;
  final String name;
  final String? variant;

  String get label =>
      variant == null || variant!.isEmpty ? name : '$name $variant';
}

/// One checklist row. Identical products share a line; `productId` is null
/// for an item printed on the receipt but absent from the catalog.
class OrderLine {
  const OrderLine({
    required this.lineId,
    required this.productId,
    required this.name,
    this.variant,
    required this.expected,
    this.packed = 0,
  });

  final int lineId;
  final int? productId;
  final String name;
  final String? variant;
  final int expected;
  final int packed;

  bool get isOffCatalog => productId == null;
  bool get complete => packed >= expected;
  int get remaining => expected - packed;

  String get label =>
      variant == null || variant!.isEmpty ? name : '$name $variant';

  OrderLine withPacked(int packed) => OrderLine(
    lineId: lineId,
    productId: productId,
    name: name,
    variant: variant,
    expected: expected,
    packed: packed,
  );

  Map<String, Object?> toJson() => {
    'line_id': lineId,
    'product_id': productId,
    'name': name,
    'variant': variant,
    'expected': expected,
    'packed': packed,
  };

  factory OrderLine.fromJson(Map<String, Object?> json) => OrderLine(
    lineId: json['line_id']! as int,
    productId: json['product_id'] as int?,
    name: json['name']! as String,
    variant: json['variant'] as String?,
    expected: json['expected']! as int,
    packed: json['packed']! as int,
  );
}

enum DiscrepancyKind { wrong, extra, missing, unknown, visibilityGap }

/// Something the packer must see or resolve before the order verifies.
class Discrepancy {
  const Discrepancy({
    required this.id,
    required this.kind,
    required this.message,
    this.lineId,
    this.productId,
  });

  final int id;
  final DiscrepancyKind kind;
  final String message;

  /// The order line involved, when there is one.
  final int? lineId;

  /// The product seen, when known. Null for off-catalog or unidentified items.
  final int? productId;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'message': message,
    'line_id': lineId,
    'product_id': productId,
  };

  factory Discrepancy.fromJson(Map<String, Object?> json) => Discrepancy(
    id: json['id']! as int,
    kind: DiscrepancyKind.values.byName(json['kind']! as String),
    message: json['message']! as String,
    lineId: json['line_id'] as int?,
    productId: json['product_id'] as int?,
  );

  @override
  String toString() => 'Discrepancy($id, ${kind.name}, $message)';
}

enum OrderStatus {
  /// Lines remain or items are being packed.
  packing,

  /// An open discrepancy or a pending check prevents verification.
  blocked,

  /// Every line is complete and nothing is unresolved.
  verified,
}
