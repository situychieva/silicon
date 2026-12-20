import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

import '../../catalog/catalog.dart';
import 'frame_buffer.dart';

const clipSide = 256;
const clipDimensions = 512;
const clipZooms = [.60, .40, .50, .75, .90];
const clipRotations = [-30, -15, 15, 30];
final clipViewCount = clipZooms.length + clipRotations.length;
const clipModel = 'mobileclip_s0_17d3c037.onnx';

/// The ONNX export takes planar RGB in [0, 1], with no mean subtraction.
Float32List _tensor(img.Image square) {
  final image = img.copyResize(
    square,
    width: clipSide,
    height: clipSide,
    interpolation: square.width > clipSide
        ? img.Interpolation.average
        : img.Interpolation.linear,
  );
  const plane = clipSide * clipSide;
  final result = Float32List(3 * plane);
  var i = 0;
  for (final p in image) {
    result[i] = p.r / 255;
    result[plane + i] = p.g / 255;
    result[2 * plane + i] = p.b / 255;
    i++;
  }
  return result;
}

List<Float32List> clipPhotoInputs(Uint8List jpeg) {
  final image = decodeUpright(jpeg);
  final short = math.min(image.width, image.height);

  Float32List view(double zoom, {int angle = 0}) {
    // Keep the crop size relative to the original, before rotation expands
    // the canvas. This preserves the label scale and avoids padded corners.
    final size = math.max(1, (short * zoom).round());
    final source = angle == 0
        ? image
        : img.copyRotate(
            image,
            angle: angle,
            interpolation: img.Interpolation.linear,
          );
    // The camera and zooms truncate half pixels. The rotation trial rounded.
    int offset(int length) =>
        angle == 0 ? (length - size) ~/ 2 : ((length - size) / 2).round();
    return _tensor(
      img.copyCrop(
        source,
        x: offset(source.width),
        y: offset(source.height),
        width: size,
        height: size,
      ),
    );
  }

  return [
    for (final zoom in clipZooms) view(zoom),
    for (final angle in clipRotations) view(clipZooms.first, angle: angle),
  ];
}

/// Resize the center square directly into planar RGB. Rotation is a change
/// of output strides, so it happens *after* sampling, as for copyRotate.
Float32List clipCameraInput((FrameBuffer, int) input, {Float32List? output}) {
  final (frame, rotation) = input;
  const n = clipSide, plane = n * n;
  final (origin, dx, dy) = switch (rotation) {
    0 => (0, 1, n),
    90 => (n - 1, n, -1),
    180 => (plane - 1, -1, -n),
    270 => (plane - n, -n, 1),
    _ => throw ArgumentError.value(rotation, 'rotation'),
  };
  final side = math.max(
    1,
    (math.min(frame.width, frame.height) * clipZooms.first).round(),
  );
  final left = (frame.width - side) ~/ 2;
  final top = (frame.height - side) ~/ 2;
  final read = pixelReader(frame);
  final rgb = Int32List(3);
  final result = output ?? Float32List(3 * plane);

  // Match image.copyResize's byte quantization before normalizing. For
  // downsampling, each source pixel belongs to exactly one output bin.
  if (side >= n) {
    final edge = Int32List(n + 1);
    for (var i = 0; i <= n; i++) {
      edge[i] = i * side ~/ n;
    }
    for (var y = 0; y < n; y++) {
      var dst = origin + y * dy;
      for (var x = 0; x < n; x++, dst += dx) {
        var r = 0, g = 0, b = 0;
        for (var sy = edge[y]; sy < edge[y + 1]; sy++) {
          for (var sx = edge[x]; sx < edge[x + 1]; sx++) {
            read(left + sx, top + sy, rgb);
            r += rgb[0];
            g += rgb[1];
            b += rgb[2];
          }
        }
        final inv = 1.0 / ((edge[x + 1] - edge[x]) * (edge[y + 1] - edge[y]));
        result[dst] = (r * inv).toInt() / 255;
        result[plane + dst] = (g * inv).toInt() / 255;
        result[2 * plane + dst] = (b * inv).toInt() / 255;
      }
    }
    return result;
  }

  // Bilinear upsampling. Keep only two source rows, converting each pixel
  // once even when several output pixels share the same four neighbors.
  var row = Uint8List(3 * side), next = Uint8List(3 * side);
  void load(Uint8List buffer, int y) {
    for (var x = 0; x < side; x++) {
      read(left + x, top + y, rgb);
      buffer[3 * x] = rgb[0];
      buffer[3 * x + 1] = rgb[1];
      buffer[3 * x + 2] = rgb[2];
    }
  }

  load(next, 0);
  var current = -1;
  final scale = side / n;
  for (var y = 0; y < n; y++) {
    final sy = (y * scale).toInt();
    final ky = y * scale - sy;
    if (sy != current) {
      current = sy;
      (row, next) = (next, row);
      if (sy + 1 < side) {
        load(next, sy + 1);
      } else {
        next = row;
      }
    }
    var dst = origin + y * dy;
    for (var x = 0; x < n; x++, dst += dx) {
      final sx = (x * scale).toInt();
      final kx = x * scale - sx;
      final nx = math.min(sx + 1, side - 1);
      for (var c = 0; c < 3; c++) {
        final a = row[3 * sx + c], b = row[3 * nx + c];
        final d = next[3 * sx + c], e = next[3 * nx + c];
        final value = a + kx * (b - a + ky * (a + e - d - b)) + ky * (d - a);
        result[c * plane + dst] = value.toInt() / 255;
      }
    }
  }
  return result;
}

double clipEmbeddingNorm(Float32List vector) {
  final norm = math.sqrt(vector.fold<double>(0, (sum, v) => sum + v * v));
  if (vector.length != clipDimensions || !norm.isFinite || norm == 0) {
    throw const FormatException('Invalid MobileCLIP output');
  }
  return norm;
}

abstract interface class ClipEncoder {
  Future<void> warmUp();
  Future<Float32List> encode(Float32List pixels);
  Future<void> close();
}

class MobileClipEncoder implements ClipEncoder {
  MobileClipEncoder._(this._cpu);
  final OrtSession _cpu;
  OrtSession? _accelerated;
  static bool? _preferAccelerator;

  static Future<OrtSession> _open(OrtProvider provider) =>
      OnnxRuntime().createSessionFromAsset(
        'assets/models/$clipModel',
        options: OrtSessionOptions(intraOpNumThreads: 2, providers: [provider]),
      );

  // Keep reference indexing on the original CPU path. Only live queries
  // may switch providers, after comparison with the CPU on this device.
  static Future<MobileClipEncoder> open() async =>
      MobileClipEncoder._(await _open(OrtProvider.CPU));

  @override
  Future<void> warmUp() async {
    final probe = Float32List(3 * clipSide * clipSide);
    for (var i = 0; i < probe.length; i++) {
      probe[i] = ((i * 13 + i ~/ clipSide) % 256) / 255;
    }
    final reference = await _run(_cpu, probe);
    clipEmbeddingNorm(reference);
    final provider = Platform.isIOS
        ? OrtProvider.CORE_ML
        : Platform.isAndroid
        ? OrtProvider.NNAPI
        : null;
    if (provider == null || _preferAccelerator == false) return;

    OrtSession? candidate;
    try {
      if (!(await OnnxRuntime().getAvailableProviders()).contains(provider)) {
        _preferAccelerator = false;
        return;
      }
      candidate = await _open(provider);
      _checkAgreement(reference, await _run(candidate, probe));
      // Benchmark only once per process. Time the full native round trip,
      // excluding session creation and the first (cold) call on each.
      if (_preferAccelerator == null) {
        final cpu = await _median(_cpu, probe, reference);
        final accelerated = await _median(candidate, probe, reference);
        _preferAccelerator = accelerated < cpu;
        debugPrint(
          'MobileCLIP median in µs: CPU $cpu, ${provider.name} $accelerated',
        );
      }
      if (_preferAccelerator!) {
        _accelerated = candidate;
        candidate = null;
      }
    } catch (error) {
      _preferAccelerator = false;
      debugPrint('MobileCLIP ${provider.name} unavailable, using CPU: $error');
    } finally {
      await _closeAccelerator(candidate);
    }
  }

  // Native cleanup errors must not prevent the CPU fallback from running.
  static Future<void> _closeAccelerator(OrtSession? session) async {
    try {
      await session?.close();
    } catch (error) {
      debugPrint('Could not close MobileCLIP accelerator: $error');
    }
  }

  static Future<int> _median(
    OrtSession session,
    Float32List input,
    Float32List reference,
  ) async {
    final times = <int>[];
    for (var i = 0; i < 5; i++) {
      final timer = Stopwatch()..start();
      final output = await _run(session, input);
      times.add(timer.elapsedMicroseconds);
      _checkAgreement(reference, output);
    }
    times.sort();
    return times[times.length ~/ 2];
  }

  static void _checkAgreement(Float32List reference, Float32List actual) {
    final scale = clipEmbeddingNorm(reference) * clipEmbeddingNorm(actual);
    var dot = 0.0;
    for (var i = 0; i < clipDimensions; i++) {
      dot += reference[i] * actual[i];
    }
    if (dot / scale < .9999) {
      throw const FormatException('Accelerated embedding differs from CPU');
    }
  }

  @override
  Future<Float32List> encode(Float32List pixels) async {
    final accelerated = _accelerated;
    if (accelerated != null) {
      try {
        final result = await _run(accelerated, pixels);
        clipEmbeddingNorm(result);
        return result;
      } catch (error) {
        _accelerated = null;
        _preferAccelerator = false;
        await _closeAccelerator(accelerated);
        debugPrint('MobileCLIP reverting to CPU: $error');
      }
    }
    return _run(_cpu, pixels);
  }

  static Future<Float32List> _run(
    OrtSession session,
    Float32List pixels,
  ) async {
    final input = await OrtValue.fromList(pixels, [1, 3, clipSide, clipSide]);
    Map<String, OrtValue>? outputs;
    try {
      outputs = await session.run({'pixel_values': input});
      final raw = await outputs['image_embeds']!.asFlattenedList();
      return Float32List.fromList(raw.cast<double>());
    } finally {
      await Future.wait([
        input.dispose(),
        for (final v in outputs?.values ?? const <OrtValue>[]) v.dispose(),
      ]);
    }
  }

  @override
  Future<void> close() async {
    await Future.wait([_cpu.close(), ?_accelerated?.close()]);
  }
}
