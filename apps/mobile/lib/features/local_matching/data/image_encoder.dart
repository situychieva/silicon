import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../domain/catalog_index.dart';
import 'preprocessing.dart';

/// Turns one preprocessed 256 × 256 view into an L2-normalized embedding.
abstract interface class ImageEncoder {
  /// Identifies the weights and runtime settings that affect the vectors.
  /// Indexes built with another ID are rebuilt.
  String get id;

  /// [chw] comes from [toChw].
  Future<Float32List> encode(Float32List chw);

  Future<void> close();
}

/// Where inference runs. Changes speed, not the stored vectors.
enum EncoderBackend {
  cpu('CPU'),

  /// Core ML on iOS, XNNPACK on Android.
  accelerated('Accelerated');

  const EncoderBackend(this.label);

  final String label;

  List<OrtProvider> get providers => switch (this) {
    EncoderBackend.cpu => [OrtProvider.CPU],
    EncoderBackend.accelerated => [
      Platform.isIOS ? OrtProvider.CORE_ML : OrtProvider.XNNPACK,
      OrtProvider.CPU,
    ],
  };
}

/// MobileCLIP-S0 image tower exported to ONNX, run with ONNX Runtime on iOS
/// and Android so both platforms use the same weights.
class OnnxImageEncoder implements ImageEncoder {
  OnnxImageEncoder._(this._session, this.id);

  static Future<OnnxImageEncoder> open({
    required String modelPath,
    required String encoderId,
    EncoderBackend backend = EncoderBackend.cpu,
  }) async {
    final session = await OnnxRuntime().createSession(
      modelPath,
      options: OrtSessionOptions(providers: backend.providers),
    );
    return OnnxImageEncoder._(session, encoderId);
  }

  final OrtSession _session;

  @override
  final String id;

  static const _input = 'pixel_values';
  static const _output = 'image_embeds';

  @override
  Future<Float32List> encode(Float32List chw) async {
    final input = await OrtValue.fromList(chw, [1, 3, kInputSize, kInputSize]);
    Map<String, OrtValue>? outputs;
    try {
      outputs = await _session.run({_input: input});
      final value = outputs[_output] ?? outputs.values.first;
      final raw = await value.asFlattenedList();
      if (raw.length != kEmbeddingSize) {
        throw StateError('Expected $kEmbeddingSize values, got ${raw.length}');
      }
      return l2Normalize(
        Float32List.fromList([for (final x in raw) (x as num).toDouble()]),
      );
    } finally {
      await input.dispose();
      for (final v in outputs?.values ?? const <OrtValue>[]) {
        await v.dispose();
      }
    }
  }

  @override
  Future<void> close() => _session.close();
}
