import 'observation.dart';
import 'order.dart';

/// Starting values from README §6 "The rules". Tune them on the clips.
class PackingRules {
  const PackingRules({
    this.framesInHand = 2,
    this.framesGone = 2,
    this.framesUnknownOverBag = 2,
    this.missingAfter = const Duration(seconds: 8),
    this.visibilityGapAfter = const Duration(seconds: 3),
    this.labelDeadline = const Duration(seconds: 4),
  });

  /// The same product in this many analyzed frames in a row is "in hand".
  final int framesInHand;

  /// An in-hand item gone from the hands this many frames is dropped.
  final int framesGone;

  /// An unidentified item over the bag this many frames needs a check.
  final int framesUnknownOverBag;

  /// Show a reminder after this much idle time with items left to pack.
  final Duration missingAfter;

  /// View blocked or bag out of sight longer than this: visibility gap.
  final Duration visibilityGapAfter;

  /// Time from first seeing an unknown item over the bag to a label result.
  final Duration labelDeadline;
}

/// What the session should do after an engine step: feedback, storage and
/// label checks. The engine itself has no side effects.
sealed class PackingEffect {
  const PackingEffect();
}

final class ItemAdded extends PackingEffect {
  const ItemAdded(this.line);
  final OrderLine line;
}

/// A packed unit was taken out again. [line] is null for a wrong or extra
/// unit that was never credited to a line.
final class ItemRemoved extends PackingEffect {
  const ItemRemoved({this.line, this.productId});
  final OrderLine? line;
  final int? productId;
}

final class AlertRaised extends PackingEffect {
  const AlertRaised(this.discrepancy);
  final Discrepancy discrepancy;
}

final class AlertCleared extends PackingEffect {
  const AlertCleared(this.discrepancy);
  final Discrepancy discrepancy;
}

/// Shown once per pause in packing.
final class MissingReminder extends PackingEffect {
  const MissingReminder(this.lines, this.message);
  final List<OrderLine> lines;
  final String message;
}

/// A scripted pickup requires matching labels in both frames.
final class LabelCheckRequested extends PackingEffect {
  const LabelCheckRequested(this.pickupId, this.seqs);
  final int pickupId;
  final List<int> seqs;
}

final class OrderVerified extends PackingEffect {
  const OrderVerified();
}

/// A correction the rules do not allow (HTTP 422 in the old contract).
class CorrectionRejected implements Exception {
  const CorrectionRejected(this.reason);
  final String reason;
  @override
  String toString() => 'CorrectionRejected: $reason';
}

/// The discrepancy is already resolved or unknown (HTTP 409). Refresh the
/// view; do not apply the correction again.
class CorrectionConflict implements Exception {
  const CorrectionConflict(this.discrepancyId);
  final int discrepancyId;
  @override
  String toString() => 'CorrectionConflict: discrepancy $discrepancyId';
}

/// The durable part of an active order, saved after every accepted change.
/// Partial pickup evidence is deliberately not part of it: after a restart
/// the engine starts from fresh frames.
class EngineSnapshot {
  const EngineSnapshot({
    required this.orderNumber,
    required this.lines,
    this.receiptWarning,
    this.extras = const {},
    this.discrepancies = const [],
    this.nextDiscrepancyId = 1,
    this.verified = false,
  });

  final String orderNumber;
  final List<OrderLine> lines;
  final String? receiptWarning;

  /// Units in the bag that are not credited to a line: wrong products and
  /// extras, by product ID.
  final Map<int, int> extras;
  final List<Discrepancy> discrepancies;
  final int nextDiscrepancyId;
  final bool verified;

  int get totalUnits => lines.fold(0, (sum, l) => sum + l.expected);
  int get packedUnits => lines.fold(0, (sum, l) => sum + l.packed);

  Map<String, Object?> toJson() => {
    'order_number': orderNumber,
    if (receiptWarning != null) 'receipt_warning': receiptWarning,
    'lines': [for (final l in lines) l.toJson()],
    'extras': {for (final e in extras.entries) '${e.key}': e.value},
    'discrepancies': [for (final d in discrepancies) d.toJson()],
    'next_discrepancy_id': nextDiscrepancyId,
    'verified': verified,
  };

  factory EngineSnapshot.fromJson(Map<String, Object?> json) => EngineSnapshot(
    orderNumber: json['order_number']! as String,
    receiptWarning: json['receipt_warning'] as String?,
    lines: [
      for (final l in (json['lines']! as List).cast<Map<String, Object?>>())
        OrderLine.fromJson(l),
    ],
    extras: {
      for (final e in (json['extras']! as Map<String, Object?>).entries)
        int.parse(e.key): e.value! as int,
    },
    discrepancies: [
      for (final d
          in (json['discrepancies']! as List).cast<Map<String, Object?>>())
        Discrepancy.fromJson(d),
    ],
    nextDiscrepancyId: json['next_discrepancy_id']! as int,
    verified: json['verified']! as bool,
  );
}

/// Turns ordered frame observations, timer ticks, label results and packer
/// corrections into counts, alerts and verification for one order.
///
/// Feed observations in capture order. A failed frame must be reported with
/// [frameFailed]; it breaks consecutive evidence and never counts as empty
/// hands.
class PackingEngine {
  PackingEngine({
    required EngineSnapshot snapshot,
    required this.catalog,
    required DateTime startedAt,
    this.rules = const PackingRules(),
  }) : orderNumber = snapshot.orderNumber,
       receiptWarning = snapshot.receiptWarning,
       _nextDiscrepancyId = snapshot.nextDiscrepancyId,
       _verified = snapshot.verified,
       _lastPackedAt = startedAt {
    for (final line in snapshot.lines) {
      _lines[line.lineId] = line;
      if (line.productId != null) _lineByProduct[line.productId!] = line.lineId;
    }
    _extras.addAll(snapshot.extras);
    for (final d in snapshot.discrepancies) {
      _open[d.id] = d;
      if (d.kind == DiscrepancyKind.visibilityGap) _gapId = d.id;
      if ((d.kind == DiscrepancyKind.wrong ||
              d.kind == DiscrepancyKind.extra) &&
          d.productId != null) {
        _productAlert[d.productId!] = d.id;
      }
    }
  }

  final String orderNumber;
  final String? receiptWarning;
  final PackingRules rules;

  /// Names for alerts, by product ID.
  final Map<int, CatalogProduct> catalog;

  final _lines = <int, OrderLine>{};
  final _lineByProduct = <int, int>{};
  final _extras = <int, int>{};
  final _open = <int, Discrepancy>{};
  final _productAlert = <int, int>{};
  int _nextDiscrepancyId;
  bool _verified;

  final _trackers = <(int, int), _ItemTracker>{};
  var _unknown = _UnknownTracker();
  final _pickups = <int, _UnknownPickup>{};
  int _nextPickupId = 1;

  DateTime _lastPackedAt;
  bool _reminded = false;
  DateTime? _blindSince;
  int? _gapId;
  DateTime? _interruptedAt;

  // -- Read access ----------------------------------------------------------

  List<OrderLine> get lines => List.unmodifiable(_lines.values);
  OrderLine? lineForProduct(int productId) => _lines[_lineByProduct[productId]];
  List<Discrepancy> get openDiscrepancies => List.unmodifiable(_open.values);
  bool get hasPendingCheck =>
      _pickups.values.any((p) => p.status == _PickupStatus.pending);

  bool get needsRecoveryCheck =>
      hasPendingCheck ||
      _trackers.isNotEmpty ||
      _unknown.streak > 0 ||
      _unknown.inHand;

  // Never restore partial frame evidence. Ask the packer to reconcile it.
  void recover(DateTime lastSeen, DateTime now, {required bool uncertain}) {
    if (uncertain &&
        !_open.values.any((d) => d.kind == DiscrepancyKind.unknown)) {
      _raise(
        DiscrepancyKind.unknown,
        'Packing was interrupted. Which item did you pack?',
        [],
      );
    }
    interrupted(lastSeen);
    resumed(now);
  }

  OrderStatus get status {
    if (_verified) return OrderStatus.verified;
    if (_open.isNotEmpty || hasPendingCheck) return OrderStatus.blocked;
    return OrderStatus.packing;
  }

  EngineSnapshot get snapshot => EngineSnapshot(
    orderNumber: orderNumber,
    receiptWarning: receiptWarning,
    lines: lines,
    extras: Map.unmodifiable(_extras),
    discrepancies: openDiscrepancies,
    nextDiscrepancyId: _nextDiscrepancyId,
    verified: _verified,
  );

  // -- Inputs ---------------------------------------------------------------

  List<PackingEffect> observe(FrameObservation o) {
    if (_verified || _interruptedAt != null) return const [];
    final effects = <PackingEffect>[];
    final now = o.capturedAt;

    // An obscured hand cannot establish that an item disappeared.
    if (!o.canSee) return frameFailed(o.seq, now);
    _checkVisibility(now, effects);
    _blindSince = null;

    // The vision report repeats an ID for each physical unit. Track each
    // occurrence independently, including when only one of two leaves view.
    final quantities = <int, int>{};
    for (final p in o.itemsInHands) {
      final index = quantities[p] ?? 0;
      quantities[p] = index + 1;
      final t = _trackers.putIfAbsent((p, index), _ItemTracker.new);
      t.absent = 0;
      t.streak++;
      if (t.streak == 1) t.firstOverBag = o.handOverBag;
      if (t.inHand) {
        t.overBag = o.handOverBag;
      } else if (t.streak >= rules.framesInHand) {
        t.inHand = true;
        t.overBag = o.handOverBag;
        if (t.firstOverBag) _onTakenFromBag(p, effects);
      }
    }
    for (final key in _trackers.keys.toList()) {
      final (p, index) = key;
      if (index < (quantities[p] ?? 0)) continue;
      final t = _trackers[key]!;
      t.streak = 0;
      if (!t.inHand) {
        _trackers.remove(key);
        continue;
      }
      t.absent++;
      if (t.absent >= rules.framesGone) {
        _trackers.remove(key);
        if (t.overBag) _onDrop(p, now, effects);
      }
    }

    _observeUnknown(o, effects);
    _afterChange(now, effects);
    return effects;
  }

  /// The frame's request failed or timed out. Breaks consecutive evidence.
  List<PackingEffect> frameFailed(int seq, DateTime capturedAt) {
    if (_verified || _interruptedAt != null) return const [];
    for (final t in _trackers.values) {
      t.streak = 0;
      t.absent = 0;
    }
    _unknown
      ..streak = 0
      ..absent = 0
      ..overBagStreak = 0
      ..overBagSeqs.clear();
    _blindSince ??= capturedAt;
    final effects = <PackingEffect>[];
    _afterChange(capturedAt, effects);
    return effects;
  }

  /// Advances timers: label deadlines, missing reminders, visibility gaps.
  List<PackingEffect> tick(DateTime now) {
    if (_verified || _interruptedAt != null) return const [];
    final effects = <PackingEffect>[];
    _afterChange(now, effects);
    return effects;
  }

  /// Applies a second-pass result once, to its original pickup. Late replies
  /// (after the deadline, a withdrawal, a correction or a reset) are ignored.
  List<PackingEffect> labelResult(
    int pickupId,
    LabelOutcome outcome,
    DateTime now,
  ) {
    if (_verified) return const [];
    final effects = <PackingEffect>[];
    _checkDeadlines(now, effects);
    final pickup = _pickups[pickupId];
    if (pickup == null || pickup.status != _PickupStatus.pending) {
      _afterChange(now, effects);
      return effects;
    }
    switch (outcome) {
      case LabelMatchedLine(:final lineId)
          when _lines[lineId]?.isOffCatalog ?? false:
        pickup
          ..status = _PickupStatus.matched
          ..lineId = lineId;
        if (pickup.dropped) _creditPickup(pickup, now, effects);
      case LabelNotOnOrder(:final observed):
        pickup.status = _PickupStatus.wrong;
        pickup.discrepancyId = _raise(
          DiscrepancyKind.wrong,
          '$observed is not on this order',
          effects,
        ).id;
      case LabelMatchedLine() || LabelUnclear():
        _failPickup(pickup, effects);
    }
    _afterChange(now, effects);
    return effects;
  }

  /// Camera stopped. Automatic decisions pause.
  void interrupted(DateTime now) {
    if (_verified) return;
    _interruptedAt ??= now;
  }

  /// Resume from fresh frames. Partial pickup evidence is discarded; an
  /// interrupted pickup needs a manual check, and a long interruption is a
  /// visibility gap.
  List<PackingEffect> resumed(DateTime now) {
    final since = _interruptedAt;
    if (since == null || _verified) return const [];
    _interruptedAt = null;
    final effects = <PackingEffect>[];
    final wasHolding = needsRecoveryCheck;
    final interruptedChecks = [
      for (final p in _pickups.values)
        if (p.status == _PickupStatus.pending) p,
    ];
    if (wasHolding &&
        (interruptedChecks.isNotEmpty ||
            !_open.values.any((d) => d.kind == DiscrepancyKind.unknown))) {
      final check = _raise(
        DiscrepancyKind.unknown,
        'Packing was interrupted. Check the item you were holding.',
        effects,
      );
      // Late label replies for these pickups are ignored from now on.
      for (final p in interruptedChecks) {
        p
          ..status = _PickupStatus.failed
          ..discrepancyId = check.id;
      }
    }
    if (now.difference(since) > rules.visibilityGapAfter && _gapId == null) {
      _gapId = _raise(
        DiscrepancyKind.visibilityGap,
        'The camera stopped. Check the bag before finishing.',
        effects,
      ).id;
    }
    _trackers.clear();
    _unknown = _UnknownTracker();
    _blindSince = null;
    _lastPackedAt = now;
    _afterChange(now, effects);
    return effects;
  }

  /// The packer requested a review of pending checks and missing lines.
  List<PackingEffect> finish(DateTime now) {
    if (_verified) return const [];
    final effects = <PackingEffect>[];
    for (final p in _pickups.values) {
      if (p.status == _PickupStatus.pending) _failPickup(p, effects);
    }
    for (final line in _lines.values) {
      if (line.complete) continue;
      final alreadyOpen = _open.values.any(
        (d) => d.kind == DiscrepancyKind.missing && d.lineId == line.lineId,
      );
      if (!alreadyOpen) {
        _raise(
          DiscrepancyKind.missing,
          '${line.label} is missing',
          effects,
          lineId: line.lineId,
          productId: line.productId,
        );
      }
    }
    _afterChange(now, effects);
    return effects;
  }

  /// A stable detection of an unfinished line counts one unit.
  /// Open checks must be resolved before packing continues.
  List<PackingEffect> markPacked(int lineId, DateTime now) {
    final line = _lines[lineId];
    if (status != OrderStatus.packing || line == null || line.complete) {
      return const [];
    }
    final effects = <PackingEffect>[];
    _credit(line, now, effects);
    _afterChange(now, effects);
    return effects;
  }

  /// The packer confirms one unit of [lineId] went into the bag.
  ///
  /// Allowed for `unknown` (any unfinished line) and `missing` (its own
  /// line). Throws [CorrectionConflict] for a resolved discrepancy and
  /// [CorrectionRejected] for an unrelated or complete line.
  List<PackingEffect> confirmAdded(
    int discrepancyId, {
    required int lineId,
    required DateTime now,
  }) {
    final d = _open[discrepancyId];
    if (d == null) throw CorrectionConflict(discrepancyId);
    final line = _lines[lineId];
    if (line == null) throw const CorrectionRejected('Unknown line');
    switch (d.kind) {
      case DiscrepancyKind.unknown:
        break;
      case DiscrepancyKind.missing when d.lineId == lineId:
        break;
      default:
        throw const CorrectionRejected('This check cannot credit that line');
    }
    if (line.complete) {
      throw const CorrectionRejected('That line is already complete');
    }
    final effects = <PackingEffect>[];
    _close(d, effects);
    _markPickupDone(discrepancyId);
    _credit(line, now, effects);
    _afterChange(now, effects);
    return effects;
  }

  /// The packer says nothing went into the bag (or a wrong item was taken
  /// out). Credits nothing.
  List<PackingEffect> confirmNotAdded(int discrepancyId, DateTime now) {
    final d = _open[discrepancyId];
    if (d == null) throw CorrectionConflict(discrepancyId);
    if (d.kind == DiscrepancyKind.visibilityGap) {
      throw const CorrectionRejected('Confirm the bag instead');
    }
    final effects = <PackingEffect>[];
    if ((d.kind == DiscrepancyKind.wrong || d.kind == DiscrepancyKind.extra) &&
        d.productId != null) {
      _extras.remove(d.productId);
      _productAlert.remove(d.productId);
    }
    _close(d, effects);
    _markPickupDone(discrepancyId);
    _afterChange(now, effects);
    return effects;
  }

  /// The packer checked the bag after a visibility gap. Item checks cannot be
  /// dismissed.
  List<PackingEffect> dismiss(int discrepancyId, DateTime now) {
    final d = _open[discrepancyId];
    if (d == null) throw CorrectionConflict(discrepancyId);
    if (d.kind != DiscrepancyKind.visibilityGap) {
      throw const CorrectionRejected('Item checks cannot be dismissed');
    }
    final effects = <PackingEffect>[];
    _close(d, effects);
    _gapId = null;
    _blindSince = null;
    _afterChange(now, effects);
    return effects;
  }

  // -- Catalog items --------------------------------------------------------

  /// A packed product appeared in hand over the bag: one unit was taken out.
  ///
  /// The README rule says "a packed item is in hand again". Read literally, a
  /// second unit picked up from the counter would cancel the first and the
  /// extra alert of clip 7 could never fire, so only a pickup that starts
  /// over the bag counts as a removal.
  void _onTakenFromBag(int productId, List<PackingEffect> effects) {
    final extra = _extras[productId] ?? 0;
    if (extra > 0) {
      _setExtra(productId, extra - 1);
      effects.add(ItemRemoved(productId: productId));
      return;
    }
    final lineId = _lineByProduct[productId];
    final line = lineId == null ? null : _lines[lineId];
    if (line != null && line.packed > 0) {
      final updated = line.withPacked(line.packed - 1);
      _lines[line.lineId] = updated;
      _reminded = false;
      effects.add(ItemRemoved(line: updated, productId: productId));
    }
  }

  void _onDrop(int productId, DateTime now, List<PackingEffect> effects) {
    final lineId = _lineByProduct[productId];
    final line = lineId == null ? null : _lines[lineId];
    if (line != null && !line.complete) {
      _credit(line, now, effects);
    } else {
      _setExtra(productId, (_extras[productId] ?? 0) + 1);
    }
  }

  void _setExtra(int productId, int count) {
    if (count <= 0) {
      _extras.remove(productId);
    } else {
      _extras[productId] = count;
    }
  }

  void _credit(OrderLine line, DateTime now, List<PackingEffect> effects) {
    final updated = line.withPacked(line.packed + 1);
    _lines[line.lineId] = updated;
    _lastPackedAt = now;
    _reminded = false;
    if (updated.complete) {
      for (final check in openDiscrepancies) {
        if (check.kind == DiscrepancyKind.missing &&
            check.lineId == line.lineId) {
          _close(check, effects);
        }
      }
    }
    effects.add(ItemAdded(updated));
  }

  /// Raises or clears WRONG and EXTRA for catalog products, from what is in
  /// the bag and what is held over it right now.
  void _syncProductAlerts(List<PackingEffect> effects) {
    final hovering = <int, int>{};
    for (final entry in _trackers.entries) {
      if (entry.value.inHand && entry.value.overBag) {
        final id = entry.key.$1;
        hovering[id] = (hovering[id] ?? 0) + 1;
      }
    }
    final products = {..._extras.keys, ...hovering.keys, ..._productAlert.keys};
    for (final p in products) {
      final lineId = _lineByProduct[p];
      final line = lineId == null ? null : _lines[lineId];
      final shouldAlert =
          (_extras[p] ?? 0) > 0 || (hovering[p] ?? 0) > (line?.remaining ?? 0);
      final openId = _productAlert[p];
      if (shouldAlert && openId == null) {
        final name = catalog[p]?.label ?? 'This item';
        _productAlert[p] = _raise(
          line == null ? DiscrepancyKind.wrong : DiscrepancyKind.extra,
          line == null
              ? '$name is not on this order'
              : 'Extra $name. Take one out.',
          effects,
          lineId: line?.lineId,
          productId: p,
        ).id;
      } else if (!shouldAlert && openId != null) {
        _productAlert.remove(p);
        final d = _open[openId];
        if (d != null) _close(d, effects);
      }
    }
  }

  // -- Unknown items --------------------------------------------------------

  void _observeUnknown(FrameObservation o, List<PackingEffect> effects) {
    final u = _unknown;
    if (o.unknownItemInHands) {
      u.absent = 0;
      u.streak++;
      if (u.streak >= rules.framesInHand) u.inHand = true;
      if (o.handOverBag) {
        u.overBagStreak++;
        u.firstOverBagAt ??= o.capturedAt;
        u.overBagSeqs.add(o.seq);
        if (u.overBagSeqs.length > 2) u.overBagSeqs.removeAt(0);
      } else {
        u.overBagStreak = 0;
        u.overBagSeqs.clear();
      }
      if (u.inHand) u.overBag = o.handOverBag;
      if (u.overBagStreak >= rules.framesUnknownOverBag && u.pickupId == null) {
        u.inHand = true;
        u.pickupId = _startPickup(u, effects);
      }
      return;
    }
    u.streak = 0;
    u.overBagStreak = 0;
    u.overBagSeqs.clear();
    if (!u.inHand) {
      _unknown = _UnknownTracker();
      return;
    }
    u.absent++;
    if (u.absent < rules.framesGone) return;
    final pickup = u.pickupId == null ? null : _pickups[u.pickupId];
    if (pickup != null) {
      if (u.overBag) {
        pickup.dropped = true;
        if (pickup.status == _PickupStatus.matched) {
          _creditPickup(pickup, o.capturedAt, effects);
        }
      } else {
        _withdrawPickup(pickup, effects);
      }
    }
    _unknown = _UnknownTracker();
  }

  int _startPickup(_UnknownTracker u, List<PackingEffect> effects) {
    final pickup = _UnknownPickup(
      id: _nextPickupId++,
      firstOverBagAt: u.firstOverBagAt!,
    );
    _pickups[pickup.id] = pickup;
    final canRead = _lines.values.any((l) => l.isOffCatalog && !l.complete);
    if (canRead) {
      pickup.status = _PickupStatus.pending;
      effects.add(LabelCheckRequested(pickup.id, List.of(u.overBagSeqs)));
    } else {
      _failPickup(pickup, effects);
    }
    return pickup.id;
  }

  void _failPickup(_UnknownPickup pickup, List<PackingEffect> effects) {
    pickup.status = _PickupStatus.failed;
    pickup.discrepancyId = _raise(
      DiscrepancyKind.unknown,
      'Check the package. Which item did you pack?',
      effects,
    ).id;
  }

  void _creditPickup(
    _UnknownPickup pickup,
    DateTime now,
    List<PackingEffect> effects,
  ) {
    pickup.done = true;
    final line = _lines[pickup.lineId]!;
    if (line.complete) {
      pickup.discrepancyId = _raise(
        DiscrepancyKind.extra,
        'Extra ${line.label}. Take one out.',
        effects,
        lineId: line.lineId,
      ).id;
    } else {
      _credit(line, now, effects);
    }
  }

  /// The unknown item left the hands without reaching the bag: it counts zero
  /// and its open check is cleared.
  void _withdrawPickup(_UnknownPickup pickup, List<PackingEffect> effects) {
    pickup
      ..status = _PickupStatus.withdrawn
      ..done = true;
    final d = pickup.discrepancyId == null ? null : _open[pickup.discrepancyId];
    if (d != null) _close(d, effects);
  }

  void _markPickupDone(int discrepancyId) {
    for (final p in _pickups.values) {
      if (p.discrepancyId == discrepancyId) p.done = true;
    }
  }

  void _checkDeadlines(DateTime now, List<PackingEffect> effects) {
    for (final p in _pickups.values) {
      if (p.status == _PickupStatus.pending &&
          now.difference(p.firstOverBagAt) > rules.labelDeadline) {
        _failPickup(p, effects);
      }
    }
  }

  // -- Shared ---------------------------------------------------------------

  void _afterChange(DateTime now, List<PackingEffect> effects) {
    _checkDeadlines(now, effects);
    _syncProductAlerts(effects);
    _checkVisibility(now, effects);
    _checkMissing(now, effects);
    _checkVerified(effects);
  }

  void _checkVisibility(DateTime now, List<PackingEffect> effects) {
    final since = _blindSince;
    if (since == null || _gapId != null) return;
    if (now.difference(since) > rules.visibilityGapAfter) {
      for (final p in _pickups.values) {
        if (p.status == _PickupStatus.pending) _failPickup(p, effects);
      }
      _trackers.clear();
      _unknown = _UnknownTracker();
      _gapId = _raise(
        DiscrepancyKind.visibilityGap,
        'The bag was out of view. Check it before finishing.',
        effects,
      ).id;
    }
  }

  void _checkMissing(DateTime now, List<PackingEffect> effects) {
    if (_reminded) return;
    final remaining = _lines.values.where((l) => !l.complete).toList();
    if (remaining.isEmpty) return;
    if (now.difference(_lastPackedAt) < rules.missingAfter) return;
    _reminded = true;
    effects.add(MissingReminder(remaining, missingMessage(remaining)));
  }

  void _checkVerified(List<PackingEffect> effects) {
    if (_verified) return;
    final holdingOverBag =
        _trackers.values.any((t) => t.inHand && t.overBag) ||
        (_unknown.inHand && _unknown.overBag);
    if (_lines.values.every((l) => l.complete) &&
        _open.isEmpty &&
        !hasPendingCheck &&
        !holdingOverBag) {
      _verified = true;
      effects.add(const OrderVerified());
    }
  }

  Discrepancy _raise(
    DiscrepancyKind kind,
    String message,
    List<PackingEffect> effects, {
    int? lineId,
    int? productId,
  }) {
    final d = Discrepancy(
      id: _nextDiscrepancyId++,
      kind: kind,
      message: message,
      lineId: lineId,
      productId: productId,
    );
    _open[d.id] = d;
    effects.add(AlertRaised(d));
    return d;
  }

  void _close(Discrepancy d, List<PackingEffect> effects) {
    if (_open.remove(d.id) != null) effects.add(AlertCleared(d));
  }
}

/// "French fries still missing", "French fries and apple pie still missing",
/// "French fries, apple pie and 2 more still missing".
String missingMessage(List<OrderLine> lines) {
  final names = [for (final l in lines) l.label];
  final String list;
  if (names.length == 1) {
    list = names.single;
  } else if (names.length == 2) {
    list = '${names[0]} and ${names[1]}';
  } else {
    list = '${names[0]}, ${names[1]} and ${names.length - 2} more';
  }
  return '$list still missing';
}

class _ItemTracker {
  int streak = 0;
  int absent = 0;
  bool inHand = false;

  /// Whether the hand was over the bag in the latest frame it was seen.
  bool overBag = false;

  /// Whether the hand was over the bag when the item first appeared.
  bool firstOverBag = false;
}

class _UnknownTracker {
  int streak = 0;
  int absent = 0;
  int overBagStreak = 0;
  bool inHand = false;
  bool overBag = false;
  DateTime? firstOverBagAt;
  final overBagSeqs = <int>[];
  int? pickupId;
}

enum _PickupStatus { created, pending, matched, wrong, failed, withdrawn }

class _UnknownPickup {
  _UnknownPickup({required this.id, required this.firstOverBagAt});

  final int id;
  final DateTime firstOverBagAt;
  _PickupStatus status = _PickupStatus.created;
  int? lineId;
  int? discrepancyId;

  /// Seen leaving the hands over the bag.
  bool dropped = false;

  /// Credited, withdrawn or resolved by the packer.
  bool done = false;
}
