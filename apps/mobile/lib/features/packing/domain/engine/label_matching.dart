import 'observation.dart';
import 'order.dart';

/// Interprets a two-view label check for the automatic packing rules.
/// Both views must show the same single item and support exactly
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
  if (!sameSingleItem ||
      views.length != 2 ||
      views.any((v) => _norm(v.name).isEmpty)) {
    return const LabelUnclear();
  }
  final labels = views.map((v) => _label(v.name!, v.variant)).toSet();
  if (labels.length != 1) return const LabelUnclear();
  final seen = labels.single;

  OrderLine? match;
  for (final line in lines) {
    final ordered = _label(line.name, line.variant);
    if (ordered.size != null &&
        seen.size != null &&
        ordered.size != seen.size) {
      continue;
    }

    // A partial read like "Fanta 500 ml" cannot establish "Fanta Orange".
    if (ordered.words.startsWith('${seen.words} ')) return const LabelUnclear();
    if (ordered.words != seen.words) continue;
    if (ordered.size != null && seen.size == null) return const LabelUnclear();

    // Check the whole order before crediting a single unfinished line.
    if (!line.isOffCatalog || line.complete || match != null) {
      return const LabelUnclear();
    }
    match = line;
  }
  if (match != null) return LabelMatchedLine(match.lineId);

  final shown = [views.first.name!.trim(), ?views.first.variant?.trim()];
  return LabelNotOnOrder(shown.join(' '));
}

String _norm(String? s) => (s ?? '')
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}0-9.,%]+', unicode: true), ' ')
    .trim();

final productSize = RegExp(
  r'(\d+(?:[.,]\d+)?)\s*(ml|cl|l|g|kg)\b',
  caseSensitive: false,
);

/// Receipt OCR returns the full label in one string. Look for size units
/// anywhere in it, using the same normalization as package variants.
({String words, String? size}) productLabelKey(String label) =>
    _label('', label);

// The receipt and package can put the flavor in different fields. Keep all
// the words together and compare the size separately in base units.
({String words, String? size}) _label(String name, String? variant) {
  final text = (variant ?? '').toLowerCase();
  final m = productSize.firstMatch(text);
  if (m == null) return (words: _norm('$name $text'), size: null);
  final rest = text.replaceRange(m.start, m.end, ' ');
  final value = double.parse(m.group(1)!.replaceAll(',', '.'));
  final (base, factor) = switch (m.group(2)) {
    'l' => ('ml', 1000),
    'cl' => ('ml', 10),
    'ml' => ('ml', 1),
    'kg' => ('g', 1000),
    _ => ('g', 1),
  };
  return (
    words: _norm('$name $rest'),
    size: '${(value * factor).round()}$base',
  );
}

/// Match a whole row to a single known label, including size and flavor.
/// This is display-only evidence, since other objects can be in view.
String? matchVisibleLabel(
  List<String> rows,
  Iterable<CatalogProduct> catalog,
  List<OrderLine> lines,
) {
  final seen = rows.map(productLabelKey).toSet();
  final matches = [
    for (final p in catalog)
      if (seen.contains(productLabelKey(p.label))) p.label,
    for (final line in lines)
      if (line.isOffCatalog && seen.contains(productLabelKey(line.label)))
        line.label,
  ];
  if (matches.length != 1) return null;
  final label = matches.single;
  final line = lines.where((l) => l.label == label).firstOrNull;
  if (line == null) return 'Not ordered · $label';
  if (line.complete) return 'Already packed · $label';
  return 'Label matches $label';
}
