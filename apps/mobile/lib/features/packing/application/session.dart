import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../vision/data/local_ocr.dart';
import '../../vision/data/local_receipt_reader.dart';
import '../data/frame_buffer.dart';
import '../data/mobile_clip_matcher.dart';
import '../data/packing_store.dart';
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
  final _photographed = <int>{};
  PackageTracker _packages = PackageTracker();
  CountedUnits _counted = CountedUnits();

  bool get _hasReference =>
      _photographed.any((id) => _engine?.lineForProduct(id)?.complete == false);

  bool get canMatchPackage =>
      running &&
      active &&
      usingMobileClip &&
      !mobileClip!.busy &&
      checks.isEmpty &&
      _hasReference;

  String get packingStatus {
    if (mobileClip != null && _hasReference) {
      if (usingMobileClip) return 'MobileCLIP · Auto-count';
      if (mobileClip!.busy) return 'Preparing MobileCLIP';
    }
    return 'Manual review';
  }

  bool get active => _engine != null;
  bool get running =>
      ready &&
      !closed &&
      storageError == null &&
      problem == null &&
      _success == null;
  bool get canScan => running && !active && !reading && !waitForRemoval;
  List<Discrepancy> get checks => _engine?.openDiscrepancies ?? [];
  List<OrderLine> get lines => _engine?.lines ?? [];
  OrderProgress? _success;
  Future<void> _writes = Future.value();
  Future<void> get saved => _writes;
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
    String? packageStatus;
    if (product != null) {
      final line = e.lineForProduct(product.id);
      if (line == null) {
        // An OCR error can leave a real product as an off-catalog line.
        final status = e.lines.any((l) => l.isOffCatalog)
            ? 'Check order'
            : 'Not ordered';
        packageStatus = '$status · ${product.label}';
      } else if (line.complete) {
        packageStatus = 'Already packed · ${product.label}';
      } else {
        packageStatus = 'Keep item out of view for 2.5 s';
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
      caption:
          packageStatus ??
          (caption.isNotEmpty
              ? caption
              : usingMobileClip && _hasReference
              ? 'Show one item at a time'
              : 'Tap Review to confirm items'),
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
    for (final ref in references) {
      if (ref.crops.isNotEmpty) _photographed.add(ref.product.id);
    }
    _used.addAll(await store.used());
    final last = (await store.orders(active: true)).firstOrNull;
    if (last != null && !closed) {
      final now = DateTime.now();
      _engine = PackingEngine(
        snapshot: last.snapshot,
        catalog: catalog,
        startedAt: now,
      )..recover(last.updated, now, uncertain: last.uncertain);
      for (final line in lines) {
        if (line.packed > 0 && !line.complete) _counted.lock(line.lineId, now);
      }
      caption = 'Order resumed';
      _save();
    }
    if (closed) return;
    ready = true;
    if (mobileClip != null && _photographed.isNotEmpty) {
      unawaited(_prepareMobileClip());
    }
    notifyListeners();
  }

  Future<void> _prepareMobileClip() async {
    await mobileClip!.prepare(store, references);
    if (!closed) notifyListeners();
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
        discardFrames();
        if (!closed) notifyListeners();
      }
    });
  }

  /// Drop partial matches and ignore outstanding camera work. Keep counts
  /// and duplicate protection until a new order starts.
  void discardFrames() {
    _generation++;
    _packages = PackageTracker();
    reading = false;
  }

  void pause(String reason) {
    if (closed) return;
    discardFrames();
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
    discardFrames();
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
    discardFrames();
    scanError = null;
    waitForRemoval = false;
    reminder = null;
    _counted = CountedUnits();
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
    caption = '';
    _save(start: true);
    final token = generation;
    await saved;
    if (token != generation || closed || storageError != null) return;
    notifyListeners();
  }

  Future<void> cameraPackage(
    FrameBuffer frame,
    int rotation,
    DateTime at,
  ) async {
    if (!canMatchPackage) return;
    final token = generation;
    final hits = await mobileClip!.shortlist(frame, rotation);
    if (closed) return;
    if (!usingMobileClip) {
      // A failed encoder is unavailable for the rest of this session.
      _packages = PackageTracker();
      notifyListeners();
      return;
    }
    if (token != generation ||
        !canMatchPackage ||
        DateTime.now().difference(at) >= PackageTracker.freshness) {
      return;
    }
    final id = MobileClipMatcher.suggestion(hits);
    final previous = _packages.visible;
    _packages.observe(id, at);
    final line = id == null ? null : _engine!.lineForProduct(id);
    final counted = _counted.observe(line?.lineId, at);
    if (!counted && line != null && !line.complete && id == _packages.visible) {
      _apply(_engine!.markPacked(line.lineId, DateTime.now()));
    } else if (_packages.visible != previous) {
      notifyListeners();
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
    discardFrames();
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
          discardFrames();
          if (!line.complete) _counted.lock(line.lineId, DateTime.now());
          reminder = null;
          caption = '${line.label} added';
          feedback(Cue.added);
        case ItemRemoved():
          caption = 'Item removed';
        case MissingReminder(:final message):
          reminder = message;
        case AlertRaised():
          discardFrames();
          feedback(Cue.warning);
        case OrderVerified():
          final s = _engine!.snapshot;
          _success = OrderProgress(
            orderNumber: s.orderNumber,
            packed: s.packedUnits,
            expected: s.totalUnits,
          );
          _engine = null;
          discardFrames();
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
    discardFrames();
    mobileClip?.dispose();
    _reset?.cancel();
    super.dispose();
  }
}
