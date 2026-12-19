import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

/// A pinned model file. The app checks the size and SHA-256 before use.
class ModelSpec {
  const ModelSpec({
    required this.encoderId,
    required this.fileName,
    required this.url,
    required this.sha256,
    required this.bytes,
  });

  /// Stored with every index built from this model.
  final String encoderId;
  final String fileName;
  final Uri url;
  final String sha256;
  final int bytes;
}

/// MobileCLIP-S0 image encoder (Apple, `apple/mobileclip_s0_timm`), as the
/// full-precision ONNX export in `Xenova/mobileclip_s0`, pinned to a commit.
/// Input `pixel_values` `[N, 3, 256, 256]` in [0, 1]; output `image_embeds`
/// `[N, 512]`, not normalized.
final mobileClipS0 = ModelSpec(
  encoderId: 'mobileclip-s0@xenova-757d59c-fp32',
  fileName: 'mobileclip_s0_vision_fp32.onnx',
  url: Uri.parse(
    'https://huggingface.co/Xenova/mobileclip_s0/resolve/'
    '757d59c9c6870a76a4b0306f05f5061bca15c39f/onnx/vision_model.onnx',
  ),
  sha256: '17d3c037b1d488c10c50e09f6009ea5a198caef4e0e8f4ea5617b7cb2d067ac0',
  bytes: 45543630,
);

/// Downloads the model once and keeps it in the app's support directory.
///
/// Without network at the venue, copy the file into place instead (iOS: the
/// app's Documents folder in Finder, then it is moved on first check).
class ModelStore {
  ModelStore({required this.directory, required this.spec, Dio? dio})
    : _dio = dio ?? Dio();

  final Directory directory;
  final ModelSpec spec;
  final Dio _dio;

  File get file => File('${directory.path}/${spec.fileName}');

  /// Returns the verified model file, or null if it is missing or corrupt.
  /// A corrupt file is deleted.
  Future<File?> verified() async {
    final f = file;
    if (!await f.exists()) return null;
    if (await f.length() != spec.bytes || await _hash(f) != spec.sha256) {
      await f.delete();
      return null;
    }
    return f;
  }

  /// Moves a manually copied model from [inbox] into place if it verifies.
  Future<File?> adoptFrom(Directory inbox) async {
    final candidate = File('${inbox.path}/${spec.fileName}');
    if (!await candidate.exists()) return null;
    if (await candidate.length() != spec.bytes ||
        await _hash(candidate) != spec.sha256) {
      return null;
    }
    await directory.create(recursive: true);
    return candidate.rename(file.path);
  }

  /// Installs model bytes shipped with the app if they verify.
  Future<File?> install(Uint8List bytes) async {
    if (bytes.length != spec.bytes ||
        sha256.convert(bytes).toString() != spec.sha256) {
      return null;
    }
    await directory.create(recursive: true);
    final partial = File('${file.path}.part');
    await partial.writeAsBytes(bytes, flush: true);
    return partial.rename(file.path);
  }

  /// Downloads, verifies and installs the model. [onProgress] gets a value
  /// from 0 to 1.
  Future<File> download({
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    await directory.create(recursive: true);
    final partial = File('${file.path}.part');
    if (await partial.exists()) await partial.delete();
    await _dio.downloadUri(
      spec.url,
      partial.path,
      cancelToken: cancelToken,
      onReceiveProgress: (received, total) {
        final size = total > 0 ? total : spec.bytes;
        onProgress?.call((received / size).clamp(0, 1).toDouble());
      },
    );
    final length = await partial.length();
    final hash = await _hash(partial);
    if (length != spec.bytes || hash != spec.sha256) {
      await partial.delete();
      throw StateError(
        'Model download failed verification ($length bytes, sha256 $hash)',
      );
    }
    return partial.rename(file.path);
  }

  static Future<String> _hash(File f) async =>
      (await sha256.bind(f.openRead()).first).toString();
}
