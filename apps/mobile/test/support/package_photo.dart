import 'package:image/image.dart' as img;

// An asymmetric two-color label with white lettering.
img.Image packagePhoto({bool blue = false}) {
  final photo = img.Image(width: 144, height: 144);
  for (final p in photo) {
    if (p.x > 24 && p.x < 120 && p.y > 48 && p.y < 96 && p.x % 24 < 12) {
      p.setRgb(245, 245, 245);
    } else if (p.y < 30 || p.y > 114) {
      p.setRgb(35, 35, 35);
    } else if (blue) {
      p.setRgb(20, 70, 210);
    } else {
      p.setRgb(210, 25, 40);
    }
  }
  return photo;
}

/// The live view leaves room around the catalog label for a hand and rim.
img.Image framedPackage() {
  final image = img.Image(width: 288, height: 288);
  img.fill(image, color: img.ColorRgb8(171, 150, 130));
  return img.compositeImage(image, packagePhoto(), dstX: 72, dstY: 72);
}
