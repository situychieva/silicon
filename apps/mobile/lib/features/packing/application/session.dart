import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../vision/data/local_ocr.dart';
import '../../vision/data/local_receipt_reader.dart';
import '../../vision/domain/receipt_parser.dart';
import '../data/bag_entry_detector.dart';
import '../data/capture.dart';
import '../data/frame_buffer.dart';
import '../data/mobile_clip_encoder.dart';
import '../data/mobile_clip_matcher.dart';
import '../data/package_matcher.dart';
import '../data/packing_store.dart';
import '../data/yolo_bag_detector.dart';
import '../domain/bag_frame.dart';
import '../domain/engine/label_matching.dart';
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
  bool _detecting = false, _encoding = false, _failed = false;
  bool get manualOnly => _failed;
  bool get canDetect =>
      running &&
      active &&
      !_failed &&
      !_matching &&
      !_detecting &&
      _engine!.canTrack;
  DateTime? _lastClip, _lastJpeg;
  ImageRegion? _lastLabelBox;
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
  Map<int, PackageSignature> _signatures = {};
  PackageTracker _packages = PackageTracker();

  bool _matching = false;
  bool get canMatchPackage =>
      running &&
      active &&
      !_matching &&
      (!usingMobileClip || !mobileClip!.busy) &&
      _signatures.isNotEmpty &&
      !_failed &&
      _engine!.canTrack;
  bool _readingLabel = false;
  VisibleLabel? _previousLabel;
  String? _labelHint;
  bool get active => _engine != null;
  bool get running =>
      ready &&
      !closed &&
      storageError == null &&
      problem == null &&
      _success == null;
  bool get canAnalyze =>
      running && active && !_readingLabel && !_failed && _engine!.canTrack;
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
        _ => _labelHint ?? hint ?? caption,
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
    _signatures = {
      for (final r in references)
        if (r.signature != null) r.product.id: r.signature!,
    };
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
    _lastCrop = null;
    notifyListeners();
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
    _matching = false;
    _readingLabel = false;
    _previousLabel = null;
    _lastCrop = null;
    _lastLabelBox = null;
    _lastJpeg = null;
    _lastClip = null;
    _labelHint = null;
    _lastFrame = null;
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
    caption = 'Show one item at a time';
    _save(start: true);
    final token = generation;
    await saved;
    if (token != generation || closed || storageError != null) return;
    notifyListeners();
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
    Recognition? match;
    try {
      if (matchPhoto &&
          canMatchPackage &&
          (!usingMobileClip || _due(_lastClip, at))) {
        if (usingMobileClip) _lastClip = at;
        match = await cameraPackage(buffer, rotation, at);
      }
      if (token != generation || !canDetect) return;

      // An idle OCR read may take several frames. Let new camera callbacks
      // keep matching photos. Never attach late text to another capture.
      if (match == null && !_engine!.hasPendingCheck) {
        final seen = _lastCrop;
        _engine!.idleFrame(
          at,
          productId: seen?.at == at ? seen?.product : null,
        );
        if (_encoding || !canAnalyze || !_due(_lastJpeg, at)) return;
        _lastJpeg = at;
        _encoding = true;
        try {
          final jpeg = await compute(encodeFrame, (buffer, rotation));
          if (token != generation || _engine!.hasPendingCheck) return;
          match = await frame(jpeg, at);
        } finally {
          _encoding = false;
        }
        if (match == null ||
            token != generation ||
            !canDetect ||
            _engine!.hasPendingCheck ||
            clock().difference(at) > maxFrameGap) {
          return;
        }
      }
    } catch (_) {
      if (token == generation) {
        pause('Could not process camera pictures. Tap Retry');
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

  bool _due(DateTime? last, DateTime at) =>
      last == null || at.difference(last).inMilliseconds >= 495;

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
  ) {
    if (!usingMobileClip) {
      return packageFrame(PackageImage.camera(frame, rotation: rotation), at);
    }
    return _observePackage(at, () async {
      final hits = await mobileClip!.shortlist(frame, rotation);
      if (!closed && !usingMobileClip) {
        _packages = PackageTracker();
        _lastCrop = null;
        notifyListeners();
      }
      final id = MobileClipMatcher.suggestion(hits);
      if (id == null) return null;
      final sideways = rotation == 90 || rotation == 270;
      final width = sideways ? frame.height : frame.width;
      final height = sideways ? frame.width : frame.height;
      final half = (width < height ? width : height) * clipZooms.first / 2;
      return (
        id: id,
        region: (
          left: .5 - half / width,
          top: .5 - half / height,
          right: .5 + half / width,
          bottom: .5 + half / height,
        ),
      );
    });
  }

  Future<Recognition?> packageFrame(PackageImage image, DateTime at) =>
      _observePackage(at, () => compute(image.locate, _signatures));

  Future<Recognition?> _observePackage(
    DateTime at,
    Future<({int id, ImageRegion region})?> Function() match,
  ) async {
    if (!canMatchPackage) return null;
    final tracker = _packages;
    final token = generation;
    _matching = true;
    try {
      final hit = await match();
      if (tracker != _packages ||
          !_engine!.canTrack ||
          clock().difference(at) >= const Duration(milliseconds: 700)) {
        return null;
      }
      final previous = tracker.visible;
      tracker.observe(hit?.id, at);
      final last = _lastCrop;
      _lastCrop = hit == null
          ? null
          : (region: hit.region, product: hit.id, at: at);
      if (tracker.visible != previous) notifyListeners();
      if (hit == null ||
          last == null ||
          hit.id != last.product ||
          !at.isAfter(last.at) ||
          at.difference(last.at) >= const Duration(milliseconds: 700) ||
          !overlaps(last.region, hit.region)) {
        return null;
      }
      final product = catalog[hit.id]!;
      return (
        at: at,
        region: hit.region,
        item: (
          lineId: _engine!.lineForProduct(hit.id)?.lineId,
          productId: hit.id,
          label: product.label,
        ),
      );
    } catch (_) {
      if (token == generation) {
        pause('Could not process camera pictures. Tap Retry');
      }
      return null;
    } finally {
      if (generation == token) _matching = false;
    }
  }

  /// Hints may use partial text. Starting a deposit requires one exact,
  /// repeated label at the same location, with its capture timestamp.
  Future<Recognition?> frame(Uint8List jpeg, DateTime at) async {
    if (!canAnalyze) return null;
    final token = generation;
    _readingLabel = true;
    try {
      final boxes = await readLabelBoxes(jpeg);
      const window = Duration(seconds: 2);
      if (token != generation ||
          !running ||
          !_engine!.canTrack ||
          clock().difference(at) >= window ||
          (_lastFrame != null && !at.isAfter(_lastFrame!))) {
        return null;
      }

      final rows = boxes.map((b) => b.text).toList();
      final label = containsReceiptDetails(rows)
          ? null
          : matchVisibleLabel(rows, catalog.values, lines);
      final box = boxes.singleOrNull;
      final region = box == null
          ? null
          : (
              left: box.left,
              top: box.top,
              right: box.right,
              bottom: box.bottom,
            );
      final stable =
          label != null &&
          label == _previousLabel &&
          at.difference(_lastFrame!) < window;
      final previous = _lastLabelBox;
      _previousLabel = label;
      _lastLabelBox = region;
      _lastFrame = at;
      final exact = label?.exactLabel;
      final hint = !stable
          ? null
          : label.lineId == null
          ? label.caption
          : 'Product detected · $exact';
      if (hint != _labelHint) {
        _labelHint = hint;
        notifyListeners();
      }
      if (!stable ||
          exact == null ||
          region == null ||
          previous == null ||
          !overlaps(previous, region)) {
        return null;
      }

      final line = lines.where((l) => l.label == exact).singleOrNull;
      final product = catalog.values
          .where((p) => p.label == exact)
          .singleOrNull;
      return (
        at: at,
        region: region,
        item: (lineId: line?.lineId, productId: product?.id, label: exact),
      );
    } on OcrFailure {
      if (token == generation) {
        pause('Could not read the label. Tap Retry or Review');
      }
      return null;
    } finally {
      if (token == generation) _readingLabel = false;
    }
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
          // Ignore work captured before this count, including the other
          // matcher still processing the same camera frame.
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
