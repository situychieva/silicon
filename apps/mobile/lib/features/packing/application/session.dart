import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../vision/data/local_ocr.dart';
import '../../vision/data/local_receipt_reader.dart';
import '../data/bag_entry_detector.dart';
import '../data/frame_buffer.dart';
import '../data/mobile_clip_encoder.dart';
import '../data/mobile_clip_matcher.dart';
import '../data/packing_store.dart';
import '../data/yolo_bag_detector.dart';
import '../domain/bag_frame.dart';
import '../domain/engine/order.dart';
import '../domain/engine/packing_engine.dart';
import '../domain/engine/receipt.dart';
import '../domain/package_tracker.dart';
import '../domain/packing_view.dart';

enum Cue { warning, added, verified }

class PackingSession extends ChangeNotifier {
  PackingSession(
    this.store,
    this.feedback, {
    this.mobileClip,
    BagEntryDetector? detector,
    this.clock = DateTime.now,
  }) : _detector = detector ?? YoloBagDetector();
  final DateTime Function() clock;
  final BagEntryDetector _detector;
  bool _detecting = false, _failed = false;
  bool get manualOnly => _failed || !usingMobileClip || !_hasReference;
  bool get canDetect =>
      running &&
      active &&
      !_detecting &&
      !_failed &&
      usingMobileClip &&
      !mobileClip!.busy &&
      _engine!.canTrack &&
      _hasReference;

  ({ImageRegion region, int product, DateTime at})? _lastCrop;
  Timer? _watchdog;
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

  bool get _hasReference =>
      _photographed.any((id) => _engine?.lineForProduct(id)?.complete == false);

  String get packingStatus {
    if (!_failed && mobileClip != null && _hasReference) {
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
    final detected = e.detected;
    final product = catalog[_packages.visible];
    final hint = switch (product) {
      null => null,
      _ when e.lineForProduct(product.id) == null =>
        'Not ordered · ${product.label}',
      _ when e.lineForProduct(product.id)!.complete =>
        'Already packed · ${product.label}',
      _ => 'Product detected · ${product.label}',
    };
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
      caption: switch (detected) {
        _ when _failed => 'Check bag · Use Review',
        _ when checks.isNotEmpty => 'Check bag',
        _ when e.approaching => 'Packing…',
        final String name => 'Product detected · $name',
        _ =>
          hint ??
              (caption.isNotEmpty
                  ? caption
                  : manualOnly
                  ? 'Tap Review to confirm items'
                  : 'Show one item at a time'),
      },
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
      final now = clock();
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
    final uncertain = e.hasPendingCheck;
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
    _lastCrop = null;
    reading = false;
  }

  void pause(String reason) {
    if (closed) return;
    discardFrames();
    problem = reason;
    final now = clock();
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
    final now = clock();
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

    _used.add(order.orderNumber);
    _engine = PackingEngine(
      snapshot: EngineSnapshot(
        orderNumber: order.orderNumber,
        lines: order.lines,
        receiptWarning: order.receiptWarning,
      ),
      catalog: catalog,
      startedAt: clock(),
    );
    caption = '';
    _save(start: true);
    final token = generation;
    await saved;
    if (token != generation || closed || storageError != null) return;
    notifyListeners();
  }

  /// Search at about 15 fps on a 30 fps stream. A qualifying crop gets
  /// the next available frame for confirmation. Keep bag tracking at 10 fps.
  bool shouldSamplePackage(DateTime now, DateTime? lastSample) {
    if (!canDetect) return false;
    if (lastSample == null) return true;
    if (!now.isAfter(lastSample)) return false;
    final elapsed = now.difference(lastSample);
    if (_engine!.hasPendingCheck) {
      return elapsed >= const Duration(milliseconds: 98);
    }
    return _lastCrop?.at == lastSample ||
        elapsed >= const Duration(milliseconds: 64);
  }

  /// Match first. Only a stable recognition or an active deposit warrants
  /// full-frame inference. Skip incoming frames instead of queuing old ones.
  Future<void> analyze(
    FrameBuffer buffer,
    int rotation,
    DateTime at, {
    bool matchPhoto = true,
  }) async {
    if (!canDetect) return;
    final token = generation;
    final match = matchPhoto ? await cameraPackage(buffer, rotation, at) : null;
    if (token != generation || !canDetect) return;
    if (match == null && !_engine!.hasPendingCheck) {
      // A dropped or stale frame cannot prove that a counted unit left view.
      if (matchPhoto && clock().difference(at) < PackageTracker.freshness) {
        _engine!.idleFrame(at, productId: _lastCrop?.product);
      }
      return;
    }
    _detecting = true;
    try {
      _watchdog = Timer(const Duration(seconds: 4), () {
        if (generation == token) _detectorFailed();
      });
      final scene = await _detector.detect(buffer, rotation, at);
      if (token != generation || !running) return;
      if (scene.at != at) throw StateError('Mismatched bag frame');
      observeBag(
        clock().difference(at) > maxFrameGap ? BagFrame(at: at) : scene,
        match: match,
      );
    } catch (_) {
      if (token == generation && !closed) _detectorFailed();
    } finally {
      _watchdog?.cancel();
      _detecting = false;
      if (closed) unawaited(_detector.close());
    }
  }

  void _detectorFailed() {
    if (closed || _failed) return;
    _failed = true;
    discardFrames();
    final e = _engine;
    if (e != null) {
      final now = clock();
      e.interrupted(now);
      _apply(e.resumed(now), force: true);
    } else {
      notifyListeners();
    }
  }

  void observeBag(BagFrame scene, {Recognition? match}) {
    if (!running || _failed || !active || !_engine!.canTrack) return;
    _step((e) => e.observe(scene, match: match));
  }

  // Persist transitions into and out of uncertainty, not every camera frame.
  void _step(List<PackingEffect> Function(PackingEngine) change) {
    final e = _engine!;
    final before = e.hasPendingCheck;
    final status = (e.detected, e.approaching);
    final effects = change(e);
    if (effects.isNotEmpty || before != e.hasPendingCheck) {
      _apply(effects, force: true);
    } else if (status != (e.detected, e.approaching)) {
      notifyListeners();
    }
  }

  Future<Recognition?> cameraPackage(
    FrameBuffer frame,
    int rotation,
    DateTime at,
  ) async {
    if (!canDetect) return null;
    final token = generation;
    final hits = await mobileClip!.shortlist(frame, rotation);
    if (closed) return null;
    if (!usingMobileClip) {
      // A failed encoder also invalidates any deposit still in progress.
      _detectorFailed();
      return null;
    }
    if (token != generation ||
        !canDetect ||
        clock().difference(at) >= PackageTracker.freshness) {
      return null;
    }

    final id = MobileClipMatcher.suggestion(hits);
    final previous = _packages.visible;
    _packages.observe(id, at);
    if (_packages.visible != previous) notifyListeners();
    final last = _lastCrop;
    if (id == null) {
      _lastCrop = null;
      return null;
    }
    // Associate the same center crop used for inference with the upright
    // frame that the bag detector will examine.
    final sideways = rotation == 90 || rotation == 270;
    final width = sideways ? frame.height : frame.width;
    final height = sideways ? frame.width : frame.height;
    final half = (width < height ? width : height) * clipCropFraction / 2;
    final region = (
      left: .5 - half / width,
      top: .5 - half / height,
      right: .5 + half / width,
      bottom: .5 + half / height,
    );
    _lastCrop = (region: region, product: id, at: at);
    if (last == null ||
        id != last.product ||
        !at.isAfter(last.at) ||
        at.difference(last.at) >= PackageTracker.freshness ||
        !overlaps(last.region, region)) {
      return null;
    }
    return (
      at: at,
      region: region,
      item: (
        lineId: _engine!.lineForProduct(id)?.lineId,
        productId: id,
        label: catalog[id]!.label,
      ),
    );
  }

  void tick() {
    if (!running || !active) return;
    final now = clock();
    final previous = _packages.visible;
    _packages.expire(now);
    if (previous != _packages.visible) notifyListeners();
    _step((e) => e.tick(now));
  }

  void finish() {
    if (!active || storageError != null) return;
    discardFrames();
    _apply(_engine!.finish(clock()));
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

  void removeOne(int lineId) {
    if (storageError != null ||
        !checks.any((d) => d.kind == DiscrepancyKind.missing) ||
        !lines.any((l) => l.lineId == lineId && l.packed > 0)) {
      return;
    }
    discardFrames();
    _apply(_engine!.removeOne(lineId, clock()));
  }

  void correct(int id, {int? lineId}) {
    final d = checks.where((d) => d.id == id).firstOrNull;
    if (d == null || storageError != null) return;
    discardFrames();
    final e = _engine!;
    final now = clock();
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
          // A count ends this transfer and its recognition history.
          discardFrames();

          reminder = null;
          caption = 'Packed · ${line.label}';
          feedback(Cue.added);
        case ItemRemoved(:final line):
          reminder = null;
          caption = 'Removed · ${line.label}';
        case MissingReminder(:final message):
          reminder = message;
        case AlertRaised():
          if (!_engine!.canTrack) discardFrames();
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
    _watchdog?.cancel();
    if (!_detecting) unawaited(_detector.close());
    mobileClip?.dispose();
    _reset?.cancel();
    super.dispose();
  }
}
