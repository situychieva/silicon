/// A product with one approved packaging photo, as used for local matching.
///
/// Until the catalog screens (mobile plan item 7) exist, the matching lab
/// keeps its own list. Later these come from the merchant's catalog, keyed by
/// the backend product ID.
class ReferenceProduct {
  const ReferenceProduct({
    required this.id,
    required this.name,
    this.variant,
    required this.photoFile,
    required this.photoSha256,
  });

  factory ReferenceProduct.fromJson(Map<String, dynamic> json) =>
      ReferenceProduct(
        id: json['id'] as int,
        name: json['name'] as String,
        variant: json['variant'] as String?,
        photoFile: json['photo_file'] as String,
        photoSha256: json['photo_sha256'] as String,
      );

  final int id;
  final String name;
  final String? variant;

  /// File name inside the lab's photo directory.
  final String photoFile;
  final String photoSha256;

  String get label =>
      variant == null || variant!.isEmpty ? name : '$name · $variant';

  ReferenceProduct copyWith({String? photoFile, String? photoSha256}) =>
      ReferenceProduct(
        id: id,
        name: name,
        variant: variant,
        photoFile: photoFile ?? this.photoFile,
        photoSha256: photoSha256 ?? this.photoSha256,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (variant != null) 'variant': variant,
    'photo_file': photoFile,
    'photo_sha256': photoSha256,
  };
}
