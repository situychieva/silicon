import 'dart:collection';
import 'dart:typed_data';

import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/receipt.dart';
import 'package:packcheck/features/vision/domain/vision_client.dart';

/// Offline [VisionClient] for tests. Returns queued
/// answers in order; an empty frame queue answers "empty hands".
///
/// Queue a [VisionFailure] instead of a value to script a failed request.
class ScriptedVisionClient implements VisionClient {
  ScriptedVisionClient({
    Iterable<Object> frames = const [],
    this.receipt,
    this.label,
    this.menu = const [],
    this.latency = Duration.zero,
  }) : _frames = Queue.of(frames);

  final Queue<Object> _frames;
  Object? receipt;
  Object? label;
  final List<MenuDraft> menu;
  final Duration latency;

  /// Number of calls per operation, for tests.
  final calls = <String, int>{};

  void queueFrames(Iterable<Object> frames) => _frames.addAll(frames);

  Future<VisionResult<T>> _answer<T>(
    String op,
    Object? scripted,
    T fallback,
  ) async {
    calls[op] = (calls[op] ?? 0) + 1;
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    return switch (scripted) {
      VisionFailure f => throw f,
      T value => VisionResult(value),
      null => VisionResult(fallback),
      _ => throw const VisionFailure(VisionFailureKind.invalidOutput),
    };
  }

  @override
  Future<VisionResult<FrameReport>> observeFrame({
    required Uint8List jpeg,
    required List<CatalogReference> references,
  }) => _answer(
    'frame',
    _frames.isEmpty ? null : _frames.removeFirst(),
    const FrameReport(),
  );

  @override
  Future<VisionResult<ReceiptRead>> readReceipt({
    required Uint8List jpeg,
    required List<CatalogProduct> catalog,
  }) => _answer(
    'receipt',
    receipt,
    const ReceiptRead(orderNumber: null, lines: [], wholeReceiptVisible: false),
  );

  @override
  Future<VisionResult<LabelRead>> readLabel({
    required Uint8List first,
    required Uint8List second,
  }) => _answer(
    'label',
    label,
    const LabelRead(
      first: LabelView(),
      second: LabelView(),
      sameSingleItem: false,
    ),
  );

  @override
  Future<VisionResult<List<MenuDraft>>> extractMenu({
    required List<Uint8List> images,
  }) => _answer('menu', menu, const <MenuDraft>[]);
}
