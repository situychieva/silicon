import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../vision/domain/vision_client.dart';
import '../data/packing_store.dart';
import '../domain/engine/frame_sequencer.dart';
import '../domain/engine/label_matching.dart';
import '../domain/engine/observation.dart';
import '../domain/engine/order.dart';
import '../domain/engine/packing_engine.dart';
import '../domain/engine/receipt.dart';
import '../domain/packing_view.dart';

enum Cue { speech, warning, added, verified }

class PackingSession extends ChangeNotifier {
  PackingSession(this.store, this.client, this.feedback, {this.replay = false});
  final PackingStore store;
  final VisionClient client;
  final void Function(Cue, String, DateTime?) feedback;
  final bool replay;
  final _frames = FrameSequencer<FrameObservation>();
  final _images = <int, Uint8List>{};
  final _sentAt = <int, DateTime>{};
  final _used = <String>{};
  List<CatalogReference> references = [];
  Map<int, CatalogProduct> catalog = {};
  PackingEngine? _engine;
  bool ready = false, reading = false, waitForRemoval = false, closed = false;
  String? problem, scanError, storageError;
  String caption = '';
  String? reminder;
  int _seq = 0;
  int? lagMs;
  int inputTokens = 0, outputTokens = 0;
  void _record(VisionUsage usage) {
    inputTokens += usage.inputTokens;
    outputTokens += usage.outputTokens;
  }

  int get generation => _frames.generation;
  int get outstanding => _images.length;
  bool get active => _engine != null;
  bool get running =>
      ready &&
      !closed &&
      storageError == null &&
      problem == null &&
      _success == null;
  bool get canAnalyze => running && active && outstanding < 4;
  bool get canScan => running && !active && !reading && !waitForRemoval;
  List<Discrepancy> get checks => _engine?.openDiscrepancies ?? [];
  List<OrderLine> get lines => _engine?.lines ?? [];
  OrderProgress? _success;
  Future<void> _writes = Future.value();
  Future<void> get saved => _writes;
  DateTime? _lastFrame;
  DateTime? _pausedAt;
  Uint8List? _previous;
  int? _previousSeq;
  Timer? _reset;

  PackingView get view {
    if (_success != null) return VerifiedView(progress: _success!);
    final e = _engine;
    if (e == null) {
      return reading
          ? const ScanView.reading()
          : ScanView.searching(afterOrder: waitForRemoval);
    }
    return ChecklistView(
      orderNumber: e.orderNumber,
      lines: [
        for (final l in e.lines)
          ChecklistLine(
            lineId: l.lineId,
            product: ProductRef(l.name, variant: l.variant),
            expected: l.expected,
            packed: l.packed,
          ),
      ],
      caption: e.hasPendingCheck ? 'Checking label…' : caption,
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
    if (!replay) {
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
    }
    if (closed) return;
    ready = true;
    notifyListeners();
  }

  void _save({bool start = false}) {
    final e = _engine!;
    final snapshot = e.snapshot;
    final uncertain = e.needsRecoveryCheck;
    if (replay) return;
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
    _frames.reset();
    _images.clear();
    _sentAt.clear();
    _previous = null;
    _previousSeq = null;
    reading = false;
    _lastFrame = null;
    lagMs = null;
  }

  void pause(String reason, {DateTime? since}) {
    if (closed) return;
    _invalidate();
    problem = reason;
    final now = DateTime.now();
    _pausedAt ??= since ?? now;
    final e = _engine;
    if (e != null) {
      e.interrupted(since ?? now);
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
    if (!waitForRemoval || _success != null) return;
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
      final result = await client.readReceipt(
        jpeg: jpeg,
        catalog: catalog.values.toList(),
      );
      if (token != generation) return;
      _record(result.usage);
      await _start(
        validateReceipt(result.value, catalog: catalog, usedNumbers: _used),
      );
    } catch (e) {
      if (token == generation) pause(_error(e, receipt: true));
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
      scanError = check.detail;
      waitForRemoval = true;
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
      ),
      catalog: catalog,
      startedAt: DateTime.now(),
    );
    caption = 'Start packing';
    _save(start: true);
    final token = generation;
    await saved;
    if (token != generation || closed || storageError != null) return;
    feedback(
      Cue.speech,
      'Order ${order.orderNumber}. ${order.totalUnits} ${order.totalUnits == 1 ? 'item' : 'items'}. Start packing.',
      null,
    );
    notifyListeners();
  }

  /// What went wrong, in words the packer can act on.
  String _error(Object e, {bool receipt = false}) {
    if (e is! VisionFailure) {
      return receipt
          ? 'Could not take the receipt photo. Check camera access in '
                'Settings, then tap Retry'
          : 'Camera or image unavailable. Tap Retry';
    }
    if (receipt) {
      return switch (e.kind) {
        VisionFailureKind.timeout =>
          'Reading the receipt took too long. Tap Retry',
        _ => 'Text recognition failed on this photo. Tap Retry',
      };
    }
    return switch (e.kind) {
      VisionFailureKind.missingKey =>
        'No OpenAI key in this build, so items are not counted '
            'automatically. Use Finish to check by hand',
      VisionFailureKind.rejectedKey =>
        'OpenAI rejected the key (expired, revoked or out of credit). '
            'Install a build with a new key',
      VisionFailureKind.rateLimited =>
        'OpenAI rate limit or quota reached. Wait a minute, then tap Retry',
      VisionFailureKind.timeout =>
        'OpenAI did not answer in time. Check the internet, then tap Retry',
      VisionFailureKind.network =>
        'No connection to OpenAI. Check Wi-Fi or mobile data, then tap Retry',
      VisionFailureKind.refused =>
        'OpenAI refused to check this frame. Tap Retry',
      VisionFailureKind.invalidOutput =>
        'OpenAI sent an answer the app could not use. Tap Retry',
      VisionFailureKind.server =>
        'OpenAI server error${e.statusCode == null ? '' : ' (HTTP ${e.statusCode})'}. '
            'Tap Retry in a moment',
    };
  }

  Future<void> frame(Uint8List jpeg, DateTime at) async {
    if (!canAnalyze) return;
    final token = generation;
    final seq = ++_seq;
    _images[seq] = jpeg;
    _sentAt[seq] = at;
    _frames.submitted(seq);
    FrameObservation report;
    try {
      final result = await client.observeFrame(
        jpeg: jpeg,
        references: references,
      );
      if (token != generation) return;
      _record(result.usage);
      report = result.value.at(seq, at);
    } catch (e) {
      if (token == generation) pause(_error(e));
      return;
    }
    for (final (id, observation) in _frames.completed(
      seq,
      report,
      generation: token,
    )) {
      if (token != generation) return;
      final o = observation!;
      lagMs = DateTime.now().difference(o.capturedAt).inMilliseconds;
      if (lagMs! > 5000) {
        pause(
          'Vision is over 5 seconds behind. Check the bag.',
          since: o.capturedAt,
        );
        return;
      }
      _sentAt.remove(id);
      final image = _images.remove(id)!;
      final e = _engine!;
      if (_lastFrame != null &&
          o.capturedAt.difference(_lastFrame!) >
              const Duration(milliseconds: 900)) {
        e.interrupted(_lastFrame!);
        _apply(e.resumed(o.capturedAt), force: true);
        if (token != generation) return;
      }
      _lastFrame = o.capturedAt;
      final effects = e.observe(o);
      for (final request in effects.whereType<LabelCheckRequested>()) {
        if (request.seqs.first == _previousSeq && request.seqs.last == id) {
          unawaited(_label(request.pickupId, _previous!, image, token));
        }
      }
      _previous = image;
      _previousSeq = id;
      if (!o.canSee) {
        caption = 'Keep the bag in view';
      } else if (o.itemsInHands.isNotEmpty) {
        caption = '${catalog[o.itemsInHands.first]?.label ?? 'Item'} in hand';
      } else if (caption.endsWith('in hand') ||
          caption == 'Keep the bag in view') {
        caption = 'Watching the bag';
      }
      _apply(effects, at: o.capturedAt, force: true);
    }
  }

  Future<void> _label(
    int id,
    Uint8List first,
    Uint8List second,
    int token,
  ) async {
    LabelOutcome outcome = const LabelUnclear();
    try {
      final response = await client.readLabel(first: first, second: second);
      if (token != generation) return;
      _record(response.usage);
      final result = response.value;
      outcome = matchLabel(
        views: [
          for (final v in [result.first, result.second])
            (name: v.name, variant: v.variant),
        ],
        sameSingleItem: result.sameSingleItem,
        lines: lines,
      );
    } catch (e) {
      if (token == generation && e is VisionFailure && e.needsKey) {
        pause(_error(e));
        return;
      }
    }
    if (token == generation) {
      _apply(_engine!.labelResult(id, outcome, DateTime.now()));
    }
  }

  void tick() {
    if (!running || !active) return;
    final now = DateTime.now();
    final oldest = _sentAt.values.firstOrNull;
    if (oldest != null && now.difference(oldest) > const Duration(seconds: 5)) {
      pause('Vision is over 5 seconds behind. Check the bag.', since: oldest);
      return;
    }
    _apply(_engine!.tick(now));
  }

  void finish() {
    if (!active || storageError != null) return;
    _apply(_engine!.finish(DateTime.now()));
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

  void _apply(List<PackingEffect> effects, {DateTime? at, bool force = false}) {
    if (closed || (!force && effects.isEmpty)) return;
    _save();
    for (final effect in effects) {
      switch (effect) {
        case ItemAdded(:final line):
          reminder = null;
          caption = '${line.label} added';
          feedback(
            Cue.added,
            line.expected == 1
                ? line.label
                : '${line.label}, ${line.packed} of ${line.expected}',
            at,
          );
        case ItemRemoved():
          caption = 'Item removed';
        case MissingReminder(:final message):
          reminder = message;
          feedback(Cue.speech, message, at);
        case AlertRaised(:final discrepancy):
          feedback(Cue.warning, discrepancy.message, at);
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
          debugPrint(
            'Order usage: $inputTokens input, $outputTokens output tokens',
          );
          inputTokens = 0;
          outputTokens = 0;
          unawaited(_verified(at));
          return;
        default:
          break;
      }
    }
    notifyListeners();
  }

  Future<void> _verified(DateTime? at) async {
    await saved;
    if (closed || storageError != null) return;
    feedback(Cue.verified, 'Order verified. Seal the bag.', at);
    notifyListeners();
    if (!replay) {
      _reset = Timer(const Duration(seconds: 3), () {
        _success = null;
        notifyListeners();
      });
    }
  }

  @override
  void dispose() {
    closed = true;
    _invalidate();
    _reset?.cancel();
    super.dispose();
  }
}
