import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../vision/data/local_ocr.dart';
import '../../vision/data/local_receipt_reader.dart';
import '../data/frame_buffer.dart';
import '../data/mobile_clip_matcher.dart';
import '../data/package_matcher.dart';
import '../data/packing_store.dart';
import '../domain/engine/label_matching.dart';
import '../domain/engine/order.dart';
import '../domain/engine/packing_engine.dart';
import '../domain/engine/receipt.dart';
import '../domain/package_tracker.dart';
import '../domain/packing_view.dart';

enum Cue { warning, added, verified }

class PackingSession extends ChangeNotifier {
  PackingSession(this.store, this.feedback, {this.mobileClip});
  final MobileClipMatcher? mobileClip;
  bool get usingMobileClip => mobileClip?.ready ?? false;
  final PackingStore store;
  final ValueChanged<Cue> feedback;
  final _used = <String>{};
  List<CatalogReference> references = [];
  Map<int, CatalogProduct> catalog = {};
  PackingEngine? _engine;
  bool ready = false, reading = false, waitForRemoval = false, closed = false;
  String? problem, scanError, storageError;
  String caption = '';
  String? reminder;
  int _generation = 0;
  int get generation => _generation;
  Map<int, PackageSignature> _signatures = {};
  PackageTracker _packages = PackageTracker();
  bool _matching = false;
  bool get canMatchPackage =>
      running &&
      active &&
      !_matching &&
      (!usingMobileClip || !mobileClip!.busy) &&
      _signatures.isNotEmpty &&
      checks.isEmpty;
  bool _readingLabel = false;
  String? _previousLabel;
  String? _labelHint;
  bool get active => _engine != null;
  bool get running =>
      ready &&
      !closed &&
      storageError == null &&
      problem == null &&
      _success == null;
  bool get canAnalyze => running && active && !_readingLabel && checks.isEmpty;
  bool get canScan => running && !active && !reading && !waitForRemoval;
  List<Discrepancy> get checks => _engine?.openDiscrepancies ?? [];
  List<OrderLine> get lines => _engine?.lines ?? [];
  OrderProgress? _success;
  Future<void> _writes = Future.value();
  Future<void> get saved => _writes;
  DateTime? _lastFrame;
  DateTime? _pausedAt;
  Timer? _reset;

  PackingView get view {
    if (_success != null) return VerifiedView(progress: _success!);
    final e = _engine;
    if (e == null) {
      return reading
          ? const ScanView.reading()
          : ScanView.searching(afterOrder: waitForRemoval);
    }
    final product = catalog[_packages.visible];
    final line = product == null
        ? null
        : e.lines.where((l) => l.productId == product.id).firstOrNull;
    String? suggestion;
    if (product != null && _labelHint == null) {
      if (line == null) {
        // An OCR error can leave a real product as an off-catalog line.
        final status = e.lines.any((l) => l.isOffCatalog)
            ? 'Check order'
            : 'Not ordered';
        suggestion = '$status · ${product.label}';
      } else if (line.complete) {
        suggestion = 'Already packed · ${product.label}';
      } else {
        suggestion = 'Looks like ${product.label}';
      }
    }
    return ChecklistView(
      orderNumber: e.orderNumber,
      receiptWarning: e.receiptWarning,
      lines: [
        for (final l in e.lines)
          ChecklistLine(
            lineId: l.lineId,
            product: ProductRef(l.name, variant: l.variant),
            expected: l.expected,
            packed: l.packed,
          ),
      ],
      caption: _labelHint ?? suggestion ?? caption,
      suggestedLineId: _labelHint == null && line != null && !line.complete
          ? line.lineId
          : null,
    );
  }

  void loadFailed() {
    if (closed) return;
    storageError = 'Could not open the catalog or saved order.';
    notifyListeners();
  }

  Future<void> load() async {
    references = await store.references();
    catalog = {for (final r in references) r.product.id: r.product};
    _signatures = {
      for (final r in references)
        if (r.signature != null) r.product.id: r.signature!,
    };
    _used.addAll(await store.used());
    final last = (await store.orders(active: true)).firstOrNull;
    if (last != null && !closed) {
      final now = DateTime.now();
      _engine = PackingEngine(
        snapshot: last.snapshot,
        catalog: catalog,
        startedAt: now,
      )..recover(last.updated, now, uncertain: last.uncertain);
      caption = 'Order resumed';
      _save();
    }
    if (closed) return;
    ready = true;
    if (mobileClip != null && _signatures.isNotEmpty) {
      unawaited(_prepareMobileClip());
    }
    notifyListeners();
  }

  Future<void> _prepareMobileClip() async {
    await mobileClip!.prepare(store, references);
    if (closed || !usingMobileClip) return;
    // Require two hits from the same matcher, even across a mid-order switch.
    _packages = PackageTracker();
    notifyListeners();
  }

  void _save({bool start = false}) {
    final e = _engine!;
    final snapshot = e.snapshot;
    final uncertain = e.needsRecoveryCheck;
    _writes = _writes.then((_) async {
      if (storageError != null) return;
      try {
        await store.save(snapshot, uncertain: uncertain, start: start);
      } catch (_) {
        storageError = 'Could not save progress. Reopen packing to recover the last saved order.';
        _invalidate();
        if (!closed) notifyListeners();
      }
    });
  }

  void _invalidate() {
    _generation++;
    _packages = PackageTracker();
    _matching = false;
    _readingLabel = false;
    _previousLabel = null;
    _labelHint = null;
    _lastFrame = null;
    reading = false;
  }

  void pause(String reason) {
    if (closed) return;
    _invalidate();
    problem = reason;
    final now = DateTime.now();
    _pausedAt ??= now;
    final e = _engine;
    if (e != null) {
      e.interrupted(now);
      // Drop incomplete evidence now, so manual checks also work offline.
      e.resumed(now);
      _save();
    }
    notifyListeners();
  }

  void resume() {
    if (closed) return;
    problem = null;
    final now = DateTime.now();
    if (_engine != null && _pausedAt != null) {
      _engine!.interrupted(_pausedAt!);
      _apply(_engine!.resumed(now), force: true);
    }
    _pausedAt = null;
    notifyListeners();
  }

  void removed() {
    if (_success != null || (!waitForRemoval && scanError == null)) return;
    waitForRemoval = false;
    scanError = null;
    notifyListeners();
  }

  Future<void> scan(Future<Uint8List> Function() capture) async {
    if (!canScan) return;
    final token = generation;
    reading = true;
    scanError = null;
    notifyListeners();
    try {
      final jpeg = await capture();
      if (token != generation) return;
      final read = await readLocalReceipt(
        jpeg: jpeg,
        catalog: catalog.values.toList(),
      );
      if (token != generation) return;
      await _start(validateReceipt(read, catalog: catalog, usedNumbers: _used));
    } on OcrFailure catch (failure) {
      if (token != generation) return;
      pause(switch (failure) {
        OcrFailure.timeout => 'Reading the receipt took too long. Tap Retry',
        OcrFailure.unavailable =>
          'Text recognition failed on this photo. Tap Retry',
      });
    } catch (_) {
      if (token == generation) {
        pause(
          'Could not take the receipt photo. Check camera access in Settings, then tap Retry',
        );
      }
    }
  }

  Future<void> manual(String number, Map<int, int> quantities) async {
    if (!ready ||
        active ||
        closed ||
        storageError != null ||
        _success != null) {
      return;
    }
    _invalidate();
    await _start(
      validateManualOrder(
        orderNumber: number,
        items: [
          for (final e in quantities.entries)
            if (e.value > 0) (productId: e.key, quantity: e.value),
        ],
        catalog: catalog,
        usedNumbers: _used,
      ),
    );
  }

  Future<void> _start(ReceiptCheck check) async {
    reading = false;
    if (check is OrderRejected) {
      // Only a finished or cancelled order requires removal. A failed
      // read can be retried as soon as the receipt settles again.
      scanError = check.detail;
      notifyListeners();
      return;
    }
    final order = check as OrderAccepted;
    _invalidate();
    scanError = null;
    waitForRemoval = false;
    reminder = null;
    _used.add(order.orderNumber);
    _engine = PackingEngine(
      snapshot: EngineSnapshot(
        orderNumber: order.orderNumber,
        lines: order.lines,
        receiptWarning: order.receiptWarning,
      ),
      catalog: catalog,
      startedAt: DateTime.now(),
    );
    caption = 'Start packing';
    _save(start: true);
    final token = generation;
    await saved;
    if (token != generation || closed || storageError != null) return;
    notifyListeners();
  }

  Future<void> cameraPackage(FrameBuffer frame, int rotation, DateTime at) {
    if (!usingMobileClip) {
      return packageFrame(PackageImage.camera(frame), at);
    }
    return _observePackage(at, () async {
      final hits = await mobileClip!.shortlist(frame, rotation);
      if (!closed && !usingMobileClip) {
        _packages = PackageTracker();
        notifyListeners();
      }
      return MobileClipMatcher.suggestion(hits);
    });
  }

  Future<void> packageFrame(PackageImage image, DateTime at) =>
      _observePackage(at, () => compute(image.match, _signatures));

  /// Both visual matchers are independent of OCR and only produce hints.
  Future<void> _observePackage(
    DateTime at,
    Future<int?> Function() match,
  ) async {
    if (!canMatchPackage) return;
    final tracker = _packages;
    final token = generation;
    _matching = true;
    try {
      final id = await match();
      if (tracker != _packages ||
          checks.isNotEmpty ||
          DateTime.now().difference(at) >= const Duration(milliseconds: 700)) {
        return;
      }
      final previous = tracker.visible;
      tracker.observe(id, at);
      if (tracker.visible != previous) notifyListeners();
    } finally {
      if (generation == token) _matching = false;
    }
  }

  /// Text can suggest a product, but cannot establish a pickup or a drop.
  /// Never feed OCR hits or misses to the engine as hand observations.
  Future<void> frame(Uint8List jpeg, DateTime at) async {
    if (!canAnalyze) return;
    final token = generation;
    _readingLabel = true;
    try {
      final rows = await readTextRows(jpeg);
      if (token != generation) return;
      final label = matchVisibleLabel(rows, catalog.values, lines);
      final recent =
          _lastFrame != null &&
          at.difference(_lastFrame!) < const Duration(seconds: 2) &&
          DateTime.now().difference(at) < const Duration(seconds: 2);
      final hint = recent && label == _previousLabel ? label : null;
      _previousLabel = label;
      _lastFrame = at;
      if (hint != _labelHint) {
        _labelHint = hint;
        notifyListeners();
      }
    } on OcrFailure {
      if (token == generation) {
        pause('Could not read the label. Tap Retry or check items by hand');
      }
    } finally {
      if (token == generation) _readingLabel = false;
    }
  }

  void tick() {
    if (!running || !active) return;
    final now = DateTime.now();
    final previous = _packages.visible;
    _packages.expire(now);
    if (previous != _packages.visible) notifyListeners();
    _apply(_engine!.tick(now));
  }

  void markPacked(int lineId) {
    if (!active || closed || storageError != null) return;
    _apply(_engine!.markPacked(lineId, DateTime.now()));
  }

  void finish() {
    if (!active || storageError != null) return;
    _apply(_engine!.finish(DateTime.now()));
  }

  /// Drop the active order without verifying it. Its number is freed, so the
  /// same receipt can be scanned again once it has been taken away.
  Future<void> cancel() async {
    final e = _engine;
    if (e == null || closed || storageError != null) return;
    final number = e.orderNumber;
    _engine = null;
    _invalidate();
    problem = null;
    _pausedAt = null;
    reminder = null;
    scanError = null;
    waitForRemoval = true;
    notifyListeners();
    _writes = _writes.then((_) async {
      if (storageError != null) return;
      try {
        await store.cancel(number);
        _used.remove(number);
      } catch (_) {
        storageError =
            'Could not cancel the order. Reopen packing to recover it.';
        if (!closed) notifyListeners();
      }
    });
    await saved;
  }

  void correct(int id, {int? lineId}) {
    final d = checks.where((d) => d.id == id).firstOrNull;
    if (d == null || storageError != null) return;
    final e = _engine!;
    final now = DateTime.now();
    try {
      _apply(
        d.kind == DiscrepancyKind.visibilityGap
            ? e.dismiss(id, now)
            : lineId == null
            ? e.confirmNotAdded(id, now)
            : e.confirmAdded(id, lineId: lineId, now: now),
      );
    } on CorrectionRejected {
      return;
    }
  }

  void _apply(List<PackingEffect> effects, {bool force = false}) {
    if (closed || (!force && effects.isEmpty)) return;
    _save();
    for (final effect in effects) {
      switch (effect) {
        case ItemAdded(:final line):
          _packages = PackageTracker();
          reminder = null;
          _labelHint = null;
          _previousLabel = null;
          caption = '${line.label} added';
          feedback(Cue.added);
        case ItemRemoved():
          caption = 'Item removed';
        case MissingReminder(:final message):
          reminder = message;
        case AlertRaised():
          _packages = PackageTracker();
          feedback(Cue.warning);
        case OrderVerified():
          final s = _engine!.snapshot;
          _success = OrderProgress(
            orderNumber: s.orderNumber,
            packed: s.packedUnits,
            expected: s.totalUnits,
          );
          _engine = null;
          _invalidate();
          waitForRemoval = true;
          problem = null;
          _pausedAt = null;
          unawaited(_verified());
          return;
        default:
          break;
      }
    }
    notifyListeners();
  }

  Future<void> _verified() async {
    await saved;
    if (closed || storageError != null) return;
    feedback(Cue.verified);
    notifyListeners();
    _reset = Timer(const Duration(seconds: 3), () {
      _success = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    closed = true;
    _invalidate();
    mobileClip?.dispose();
    _reset?.cancel();
    super.dispose();
  }
}
