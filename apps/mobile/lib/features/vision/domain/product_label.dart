String _norm(String s) =>
    s.replaceAll(RegExp(r'[^\p{L}0-9.,%]+', unicode: true), ' ').trim();

final productSize = RegExp(
  r'(\d+(?:[.,]\d+)?)\s*(ml|cl|l|g|kg)\b',
  caseSensitive: false,
);

/// Compare names and sizes from receipts against the local catalog.
({String words, String? size}) productLabelKey(String label) {
  final text = label.toLowerCase();
  final m = productSize.firstMatch(text);
  if (m == null) return (words: _norm(text), size: null);
  final rest = text.replaceRange(m.start, m.end, ' ');
  final value = double.parse(m.group(1)!.replaceAll(',', '.'));
  final (base, factor) = switch (m.group(2)) {
    'l' => ('ml', 1000),
    'cl' => ('ml', 10),
    'ml' => ('ml', 1),
    'kg' => ('g', 1000),
    _ => ('g', 1),
  };
  return (words: _norm(rest), size: '${(value * factor).round()}$base');
}
