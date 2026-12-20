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

final _letter = RegExp(r'\p{L}', unicode: true);

bool _partialLabel(
  ({String words, String? size}) row,
  ({String words, String? size}) product,
) {
  if (row.size != null && product.size != null && row.size != product.size) {
    return false;
  }
  // A package can show just "fries" or add text around "French fries".
  // Require whole words and ignore quantities and single-letter size codes.
  final (part, whole) = row.words.length <= product.words.length
      ? (row.words, product.words)
      : (product.words, row.words);
  return part.length >= 3 &&
      ' $whole '.contains(' $part ') &&
      _letter.hasMatch(part);
}

/// Only a full name and variant can identify a line for counting. A partial
/// match can still help the packer position the label.
typedef VisibleLabel = ({String caption, int? lineId, String? exactLabel});

VisibleLabel? matchVisibleLabel(
  List<String> rows,
  Iterable<CatalogProduct> catalog,
  List<OrderLine> lines,
) {
  if (rows.isEmpty) return null;
  final seen = rows.map(productLabelKey).toSet();
  // A size printed on its own line can narrow a match, never identify it.
  final sizes = [
    for (final row in seen)
      if (row.words.isEmpty) ?row.size,
  ];
  if (sizes.length > 1) return null;
  final separateSize = sizes.firstOrNull;

  final labels = [
    for (final p in catalog) p.label,
    for (final line in lines)
      if (line.isOffCatalog) line.label,
  ];
  final candidates = [
    for (final label in labels) (label: label, key: productLabelKey(label)),
  ];
  String? label;
  var exact = false;
  for (final (:words, :size) in seen) {
    if (words.isEmpty) continue;
    if (separateSize != null && size != null && separateSize != size) {
      return null;
    }
    final row = (words: words, size: size ?? separateSize);
    var matches = candidates.where((c) => c.key == row).toList();
    if (matches.isEmpty) {
      matches = candidates.where((c) => _partialLabel(row, c.key)).toList();
    }
    if (matches.isEmpty) continue;
    final match = matches.singleOrNull;
    if (match == null || (label != null && label != match.label)) return null;
    label = match.label;
    if (match.key == row && _letter.hasMatch(words)) exact = true;
  }
  if (label == null) {
    // A fully read, different size of the same named product is a wrong
    // item even when that size is missing from the restaurant catalog.
    if (seen.length == 1) {
      final row = seen.single;
      if (row.size != null &&
          _letter.hasMatch(row.words) &&
          candidates.any(
            (c) =>
                c.key.words == row.words &&
                c.key.size != null &&
                c.key.size != row.size,
          )) {
        return (
          caption: 'Not ordered · ${rows.first}',
          lineId: null,
          exactLabel: rows.first,
        );
      }
    }
    return null;
  }
  final exactLabel = exact ? label : null;
  final line = lines.where((l) => l.label == label).singleOrNull;
  if (line == null) {
    return (
      caption: 'Not ordered · $label',
      lineId: null,
      exactLabel: exactLabel,
    );
  }
  if (line.complete) {
    return (
      caption: 'Already packed · $label',
      lineId: null,
      exactLabel: exactLabel,
    );
  }
  return (
    caption: exact ? 'Label matches $label' : 'Show full label · $label',
    lineId: exact ? line.lineId : null,
    exactLabel: exactLabel,
  );
}
