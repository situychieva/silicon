import 'dart:typed_data';

// Raw camera frames, copied out of the `camera` plugin so they can cross into
// an isolate, and per-pixel RGB access to them.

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

typedef PixelReader = void Function(int x, int y, Int32List rgb);

PixelReader pixelReader(FrameBuffer frame) {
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
