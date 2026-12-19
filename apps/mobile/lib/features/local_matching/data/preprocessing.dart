import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Side of the square MobileCLIP-S0 input.
const kInputSize = 256;

/// Share of each image dimension kept around the center, as in the
/// 19 December benchmark (`docs/benchmarks/packaging-2026-12-19.md`).
const kCenterFraction = 0.6;

/// Bump when anything below changes the pixels fed to the encoder. Indexes
/// built with a different version are rebuilt, never mixed.
///
/// v1: central 60% of width and height → central square → box-filtered to
/// 256 × 256 → RGB scaled to [0, 1], no mean or std normalization (MobileCLIP
/// uses mean 0 and std 1).
const kPreprocessingVersion = 'mclip-center60-box256-v1';

/// Photos are downscaled to this shortest side right after decoding. The
/// smallest reference view (40% zoom) still has 256 source pixels.
const kWorkingShortSide = 640;

/// Decodes a JPEG or PNG, applies its EXIF orientation and downscales it so
/// its shorter side is at most [maxShortSide].
img.Image decodeUpright(
  Uint8List bytes, {
  int maxShortSide = kWorkingShortSide,
}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('Unsupported or corrupt image');
  }
  var image = img.bakeOrientation(decoded);
  final short = math.min(image.width, image.height);
  if (short > maxShortSide) {
    final scale = maxShortSide / short;
    image = img.copyResize(
      image,
      width: (image.width * scale).round(),
      height: (image.height * scale).round(),
      interpolation: img.Interpolation.average,
    );
  }
  return image;
}

/// Takes the square of side `fraction × shorter side` centered at
/// ([centerX], [centerY]) (relative coordinates, clamped to stay inside the
/// image) and scales it to [kInputSize]. Returns packed RGB bytes.
Uint8List squareView(
  img.Image src, {
  double fraction = kCenterFraction,
  double centerX = 0.5,
  double centerY = 0.5,
}) {
  final side = math.max(
    1,
    (fraction * math.min(src.width, src.height)).round(),
  );
  final x0 = (centerX * src.width - side / 2).round().clamp(
    0,
    src.width - side,
  );
  final y0 = (centerY * src.height - side / 2).round().clamp(
    0,
    src.height - side,
  );
  final crop = img.copyCrop(src, x: x0, y: y0, width: side, height: side);
  final resized = side == kInputSize
      ? crop
      : img.copyResize(
          crop,
          width: kInputSize,
          height: kInputSize,
          interpolation: side > kInputSize
              ? img.Interpolation.average
              : img.Interpolation.linear,
        );
  return rgbBytes(resized);
}

/// Packed 8-bit RGB pixels of [image], dropping any alpha channel.
Uint8List rgbBytes(img.Image image) {
  final rgb = image.format == img.Format.uint8 && image.numChannels == 3
      ? image
      : image.convert(format: img.Format.uint8, numChannels: 3);
  return rgb.getBytes(order: img.ChannelOrder.rgb);
}

/// Wraps packed RGB bytes from [squareView] as an image.
img.Image imageFromRgb(Uint8List rgb, {int size = kInputSize}) =>
    img.Image.fromBytes(
      width: size,
      height: size,
      bytes: rgb.buffer,
      bytesOffset: rgb.offsetInBytes,
      numChannels: 3,
    );

/// Converts packed RGB bytes to the encoder's `[1, 3, 256, 256]` float input
/// (channel-first, values in [0, 1]).
Float32List toChw(Uint8List rgb) {
  const plane = kInputSize * kInputSize;
  if (rgb.length != plane * 3) {
    throw ArgumentError.value(rgb.length, 'rgb.length');
  }
  final out = Float32List(plane * 3);
  for (var i = 0; i < plane; i++) {
    out[i] = rgb[i * 3] / 255.0;
    out[plane + i] = rgb[i * 3 + 1] / 255.0;
    out[2 * plane + i] = rgb[i * 3 + 2] / 255.0;
  }
  return out;
}

// ---------------------------------------------------------------------------
// Camera frames
// ---------------------------------------------------------------------------

enum FrameFormat {
  /// iOS: one plane, 4 bytes per pixel in B, G, R, A order.
  bgra8888,

  /// Android YUV_420_888 (three planes) or NV12/NV21-style (two planes, U and
  /// V interleaved in the second).
  yuv420,
}

class FramePlane {
  const FramePlane({
    required this.bytes,
    required this.bytesPerRow,
    this.bytesPerPixel,
  });

  final Uint8List bytes;
  final int bytesPerRow;
  final int? bytesPerPixel;
}

/// A raw camera image as delivered by the `camera` plugin, copied so it can
/// cross into an isolate.
class FrameBuffer {
  const FrameBuffer({
    required this.width,
    required this.height,
    required this.format,
    required this.planes,
  });

  final int width;
  final int height;
  final FrameFormat format;
  final List<FramePlane> planes;
}

/// Same region and output as [squareView], sampled straight from a camera
/// buffer. [rotation] is the clockwise turn, in degrees (0, 90, 180 or 270),
/// that makes the buffer upright.
Uint8List squareViewFromFrame(
  FrameBuffer frame, {
  int rotation = 0,
  double fraction = kCenterFraction,
}) {
  if (rotation % 90 != 0) throw ArgumentError.value(rotation, 'rotation');
  final r = ((rotation % 360) + 360) % 360;
  final w = frame.width;
  final h = frame.height;
  final uprightW = r == 90 || r == 270 ? h : w;
  final uprightH = r == 90 || r == 270 ? w : h;
  final side = fraction * math.min(uprightW, uprightH);
  final x0 = (uprightW - side) / 2;
  final y0 = (uprightH - side) / 2;
  final step = side / kInputSize;
  // Box filter: average s × s samples per output pixel when shrinking.
  final s = step.ceil().clamp(1, 4);
  final sampleCount = s * s;
  final pixel = _pixelReader(frame);

  final out = Uint8List(kInputSize * kInputSize * 3);
  final rgb = Int32List(3);
  for (var oy = 0; oy < kInputSize; oy++) {
    for (var ox = 0; ox < kInputSize; ox++) {
      var sr = 0, sg = 0, sb = 0;
      for (var j = 0; j < s; j++) {
        final v = (y0 + (oy + (j + 0.5) / s) * step).floor().clamp(
          0,
          uprightH - 1,
        );
        for (var i = 0; i < s; i++) {
          final u = (x0 + (ox + (i + 0.5) / s) * step).floor().clamp(
            0,
            uprightW - 1,
          );
          // Map upright (u, v) back to buffer (x, y).
          final int x, y;
          switch (r) {
            case 90:
              x = v;
              y = h - 1 - u;
            case 180:
              x = w - 1 - u;
              y = h - 1 - v;
            case 270:
              x = w - 1 - v;
              y = u;
            default:
              x = u;
              y = v;
          }
          pixel(x, y, rgb);
          sr += rgb[0];
          sg += rgb[1];
          sb += rgb[2];
        }
      }
      final o = (oy * kInputSize + ox) * 3;
      out[o] = (sr / sampleCount).round();
      out[o + 1] = (sg / sampleCount).round();
      out[o + 2] = (sb / sampleCount).round();
    }
  }
  return out;
}

typedef _PixelReader = void Function(int x, int y, Int32List rgb);

_PixelReader _pixelReader(FrameBuffer frame) {
  switch (frame.format) {
    case FrameFormat.bgra8888:
      final p = frame.planes.first;
      final stride = p.bytesPerRow;
      final bytes = p.bytes;
      return (x, y, rgb) {
        final i = y * stride + x * 4;
        rgb[0] = bytes[i + 2];
        rgb[1] = bytes[i + 1];
        rgb[2] = bytes[i];
      };
    case FrameFormat.yuv420:
      final yp = frame.planes[0];
      final yBytes = yp.bytes;
      final yStride = yp.bytesPerRow;
      final int Function(int x, int y) uAt;
      final int Function(int x, int y) vAt;
      if (frame.planes.length >= 3) {
        final up = frame.planes[1];
        final vp = frame.planes[2];
        final uStride = up.bytesPerRow;
        final vStride = vp.bytesPerRow;
        final uPixel = up.bytesPerPixel ?? 1;
        final vPixel = vp.bytesPerPixel ?? 1;
        uAt = (x, y) => up.bytes[(y >> 1) * uStride + (x >> 1) * uPixel];
        vAt = (x, y) => vp.bytes[(y >> 1) * vStride + (x >> 1) * vPixel];
      } else {
        // NV12: U then V, interleaved.
        final uv = frame.planes[1];
        final stride = uv.bytesPerRow;
        uAt = (x, y) => uv.bytes[(y >> 1) * stride + (x >> 1) * 2];
        vAt = (x, y) => uv.bytes[(y >> 1) * stride + (x >> 1) * 2 + 1];
      }
      return (x, y, rgb) {
        // Full-range BT.601 (JFIF), what Android cameras deliver.
        final yy = yBytes[y * yStride + x];
        final u = uAt(x, y) - 128;
        final v = vAt(x, y) - 128;
        rgb[0] = (yy + 1.402 * v).round().clamp(0, 255);
        rgb[1] = (yy - 0.344136 * u - 0.714136 * v).round().clamp(0, 255);
        rgb[2] = (yy + 1.772 * u).round().clamp(0, 255);
      };
  }
}
