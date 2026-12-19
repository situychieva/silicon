import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../packing/domain/engine/order.dart';

class Product {
  Product({
    this.id,
    required this.name,
    this.variant,
    this.category,
    this.price,
    this.photo,
    this.review,
  });
  int? id;
  String name;
  String? variant, category, photo, review;
  num? price;

  String get key => '${name.trim()}|${variant?.trim() ?? ''}'
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ');
  CatalogProduct get catalog =>
      CatalogProduct(id: id!, name: name, variant: variant);
  Map<String, Object?> toRow() => {
    'id': id,
    'name': name,
    'variant': variant,
    'category': category,
    'price': price,
    'photo': photo,
  };
  Product.fromRow(Map<String, Object?> r)
    : id = r['id'] as int?,
      name = r['name'] as String,
      variant = r['variant'] as String?,
      category = r['category'] as String?,
      price = r['price'] as num?,
      photo = r['photo'] as String?;
}

class MenuDraft {
  const MenuDraft({
    required this.name,
    this.variant,
    this.price,
    this.category,
    this.needsReview = false,
    this.note,
  });

  final String name;
  final String? variant;
  final num? price;
  final String? category;
  final bool needsReview;
  final String? note;
}

void mergeMenu(List<Product> products, List<MenuDraft> drafts) {
  final existing = {for (final p in products) p.key: p};
  for (final d in drafts) {
    final candidate = Product(
      name: d.name.trim(),
      variant: d.variant,
      category: d.category,
      price: d.price,
    );
    final p = existing.putIfAbsent(candidate.key, () {
      products.add(candidate);
      return candidate;
    });
    p.category ??= d.category;
    p.price ??= d.price;
    if (d.needsReview || p.name.isEmpty) {
      p.review = d.note ?? 'Check this product';
    }
    if (d.price != null && p.price != d.price) {
      p.review = 'Conflicting prices: ${p.price} and ${d.price}';
    }
  }
}

Uint8List resizeJpeg(Uint8List bytes, int longest) =>
    encodeResizedJpeg(decodeUpright(bytes), longest);

img.Image decodeUpright(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Unsupported image');
  return img.bakeOrientation(decoded);
}

Uint8List encodeResizedJpeg(img.Image upright, int longest) {
  final wide = upright.width >= upright.height;
  final resized = (wide ? upright.width : upright.height) <= longest
      ? upright
      : img.copyResize(
          upright,
          width: wide ? longest : null,
          height: wide ? null : longest,
        );
  return img.encodeJpg(resized, quality: 85);
}
