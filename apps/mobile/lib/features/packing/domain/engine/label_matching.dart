import 'observation.dart';
import 'order.dart';

/// Decides what a label read means for the order (README §6, off-catalog
/// step 2): both views must show the same single item and support exactly
/// one unfinished off-catalog line, including any printed size or flavor.
///
/// [views] are the name and variant read from each frame (null = unclear).
/// "Fanta Orange 500 ml" matches "Fanta Orange 0.5 L"; an orange bottle with
/// no readable name or size does not.
LabelOutcome matchLabel({
  required List<({String? name, String? variant})> views,
  required bool sameSingleItem,
  required List<OrderLine> lines,
}) {
  if (!sameSingleItem || views.length < 2) return const LabelUnclear();
  final names = views.map((v) => _norm(v.name)).toList();
  if (names.any((n) => n.isEmpty) || names.toSet().length != 1) {
    return const LabelUnclear();
  }
  final sizes = views.map((v) => _size(v.variant)).toSet();
  final flavors = views.map((v) => _norm(v.variant)).toSet();
  if (sizes.length != 1 || (sizes.single == null && flavors.length != 1)) {
    return const LabelUnclear();
  }
  final name = names.first;
  final size = sizes.whereType<String>().firstOrNull;
  final variantText = flavors.where((f) => f.isNotEmpty).firstOrNull;

  // Lines on the whole order with the same product name.
  final sameName = [
    for (final l in lines)
      if (_norm(l.name) == name || _norm(l.label).startsWith('$name ')) l,
  ];
  final offCatalog = [
    for (final l in sameName)
      if (l.isOffCatalog && !l.complete) l,
  ];

  bool fits(OrderLine l) {
    final lineSize = _size(l.variant);
    if (lineSize != null) return size == lineSize;
    final lineVariant = _norm(l.variant);
    return lineVariant.isEmpty || lineVariant == variantText;
  }

  final candidates = offCatalog.where(fits).toList();
  if (candidates.length == 1) {
    // The size or flavor must be readable when the line has one.
    final line = candidates.single;
    if (line.variant != null && size == null && variantText == null) {
      return const LabelUnclear();
    }
    return LabelMatchedLine(line.lineId);
  }
  if (candidates.length > 1) return const LabelUnclear();

  // A clearly read product absent from the whole order is a wrong item; a
  // read without a size cannot rule out the ordered one.
  final orderedSameName = sameName.where(fits).isNotEmpty;
  if (!orderedSameName && (size != null || sameName.isEmpty)) {
    final shown = [views.first.name!.trim(), ?views.first.variant?.trim()];
    return LabelNotOnOrder(shown.join(' '));
  }
  return const LabelUnclear();
}

String _norm(String? s) => (s ?? '')
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}0-9.,%]+', unicode: true), ' ')
    .trim();

/// "0.5 L", "500 ml", "0,5l" → "500ml". Null when no size is printed.
String? _size(String? s) {
  final m = RegExp(r'(\d+(?:[.,]\d+)?)\s*(ml|cl|l|g|kg)\b')
      .firstMatch((s ?? '').toLowerCase());
  if (m == null) return null;
  final value = double.parse(m.group(1)!.replaceAll(',', '.'));
  final (base, factor) = switch (m.group(2)) {
    'l' => ('ml', 1000),
    'cl' => ('ml', 10),
    'ml' => ('ml', 1),
    'kg' => ('g', 1000),
    _ => ('g', 1),
  };
  return '${(value * factor).round()}$base';
}
