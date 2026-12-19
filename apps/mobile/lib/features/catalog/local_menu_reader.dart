import 'dart:typed_data';

import '../packing/domain/engine/label_matching.dart';
import '../vision/data/local_ocr.dart';
import 'catalog.dart';

/// Read pages one at a time and only merge once the whole batch succeeds.
Future<List<MenuDraft>> readLocalMenu(List<Uint8List> pages) async {
  final drafts = <MenuDraft>[];
  for (final (index, page) in pages.indexed) {
    final rows = await readTextRows(page);
    final items = rows.map(_menuItem).nonNulls.toList();
    if (items.isEmpty) {
      throw FormatException(
        'No products on page ${index + 1}. Retake it or remove it.',
      );
    }
    drafts.addAll(items);
  }
  return drafts;
}

final _price = RegExp(
  r"[\s.·]+[$€£]?\s*(\d{1,3}(?: \d{3})+|\d+)([.,]\d{1,2})?\s*(?:uzs|sum|so['’ʻ]?m|сум)?$",
  caseSensitive: false,
  unicode: true,
);
final _letter = RegExp(r'\p{L}', unicode: true);

/// Simple menus have one product per row, optionally followed by a price.
/// OCR cannot reliably distinguish headings from names, so require review.
MenuDraft? _menuItem(String row) {
  final text = row.trim().replaceAll(RegExp(r'\s+'), ' ');
  final price = _price.firstMatch(text);
  final label = text.substring(0, price?.start).trim();
  final size = productSize.firstMatch(label);
  final name = size == null
      ? label
      : label.replaceRange(size.start, size.end, '').trim();
  if (!_letter.hasMatch(name) || name.toLowerCase() == 'menu') return null;
  return MenuDraft(
    name: name,
    variant: size?[0],
    price: price == null
        ? null
        : num.tryParse(
            price[1]!.replaceAll(' ', '') +
                (price[2] ?? '').replaceAll(',', '.'),
          ),
    needsReview: true,
    note: 'Check the scanned name, size and price',
  );
}
