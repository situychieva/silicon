import 'dart:typed_data';

import '../../packing/domain/engine/observation.dart';
import '../../packing/domain/engine/order.dart';
import '../../packing/domain/engine/receipt.dart';

/// The four vision operations of the v0 plan (README §10 "Vision client").
///
/// The live client uses local OCR for receipts and OpenAI for the remaining
/// operations on the private demo phone. Order state, frame
/// sequencing and pickup identity stay in Dart, never in the client.
abstract interface class VisionClient {
  /// Reads a full-resolution photo against the catalog without uploading it.
  Future<VisionResult<ReceiptRead>> readReceipt({
    required Uint8List jpeg,
    required List<CatalogProduct> catalog,
  });

  /// Answers the per-frame question for one sampled frame. Never receives the
  /// extracted order.
  Future<VisionResult<FrameReport>> observeFrame({
    required Uint8List jpeg,
    required List<CatalogReference> references,
  });

  /// Reads the label of an unknown item from two frames of the same pickup.
  Future<VisionResult<LabelRead>> readLabel({
    required Uint8List first,
    required Uint8List second,
  });

  /// P1: drafts products from a batch of menu photos and screenshots.
  Future<VisionResult<List<MenuDraft>>> extractMenu({
    required List<Uint8List> images,
  });
}

/// A catalog product with its compact packaging photo (about 512 × 288).
class CatalogReference {
  const CatalogReference({required this.product, this.packagingJpeg});

  final CatalogProduct product;
  final Uint8List? packagingJpeg;
}

/// The per-frame answer, before the session attaches `seq` and capture time.
class FrameReport {
  const FrameReport({
    this.itemsInHands = const [],
    this.unknownItemInHands = false,
    this.handOverBag = false,
    this.bagVisible = true,
    this.viewBlocked = false,
  });

  final List<int> itemsInHands;
  final bool unknownItemInHands;
  final bool handOverBag;
  final bool bagVisible;
  final bool viewBlocked;

  FrameObservation at(int seq, DateTime capturedAt) => FrameObservation(
    seq: seq,
    capturedAt: capturedAt,
    itemsInHands: itemsInHands,
    unknownItemInHands: unknownItemInHands,
    handOverBag: handOverBag,
    bagVisible: bagVisible,
    viewBlocked: viewBlocked,
  );
}

/// What one frame of an unknown package shows. Null means unclear.
class LabelView {
  const LabelView({this.labelText, this.name, this.variant});

  final String? labelText;
  final String? name;
  final String? variant;
}

class LabelRead {
  const LabelRead({
    required this.first,
    required this.second,
    required this.sameSingleItem,
  });

  final LabelView first;
  final LabelView second;

  /// Both views show the same single item.
  final bool sameSingleItem;
}

/// P1 menu import draft.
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

/// Token use and time for one request, for the per-bag cost report.
class VisionUsage {
  const VisionUsage({
    this.inputTokens = 0,
    this.cachedInputTokens = 0,
    this.outputTokens = 0,
    this.elapsed = Duration.zero,
  });

  final int inputTokens;
  final int cachedInputTokens;
  final int outputTokens;
  final Duration elapsed;
}

class VisionResult<T> {
  const VisionResult(this.value, [this.usage = const VisionUsage()]);

  final T value;
  final VisionUsage usage;
}

enum VisionFailureKind {
  /// No key entered. Keep receipt scanning and manual checks available.
  missingKey,

  /// The key was rejected (401/403). Ask for private re-entry.
  rejectedKey,

  /// Back off and keep the key.
  rateLimited,
  timeout,
  network,

  /// The model refused.
  refused,

  /// The output did not match the schema or the catalog.
  invalidOutput,

  /// Any other HTTP status, including redirects (never followed).
  server,
}

/// A sanitized error: a category and at most an HTTP status. Never carries
/// the key, headers, image bodies or raw response text.
class VisionFailure implements Exception {
  const VisionFailure(this.kind, {this.statusCode});

  final VisionFailureKind kind;
  final int? statusCode;

  /// Whether live recognition should stop until a key is entered again.
  bool get needsKey =>
      kind == VisionFailureKind.missingKey ||
      kind == VisionFailureKind.rejectedKey;

  @override
  String toString() =>
      'VisionFailure(${kind.name}${statusCode == null ? '' : ', $statusCode'})';
}
