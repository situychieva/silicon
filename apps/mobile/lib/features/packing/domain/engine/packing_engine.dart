import '../bag_frame.dart';
import '../package_tracker.dart';
import 'order.dart';
import 'rim_transfer.dart';

/// Starting values from README §6 "The rules". Tune them on the clips.
class PackingRules {
  const PackingRules({
    this.missingAfter = const Duration(seconds: 8),
    this.visibilityGapAfter = const Duration(seconds: 3),
    this.releaseDeadline = const Duration(seconds: 4),
  });

  /// Show a reminder after this much idle time with items left to pack.
  final Duration missingAfter;

  /// Require a bag check after a prolonged camera interruption.
  final Duration visibilityGapAfter;

  /// Ask for review if the hand reached the rim but release is still unclear.
  final Duration releaseDeadline;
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

/// A packer corrected one previously counted unit during Review.
final class ItemRemoved extends PackingEffect {
  const ItemRemoved(this.line);
  final OrderLine line;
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

/// Identity from a stable photo or exact label on a single package.
typedef ProductIdentity = ({int? lineId, int? productId, String label});

/// A stable recognition and its crop belong to one exact camera capture.
typedef Recognition = ({DateTime at, ProductIdentity item, ImageRegion region});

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
/// Only continuous observations of a tracked transfer can credit a line.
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
    }
    for (final line in lines) {
      if (line.packed > 0 && !line.complete) {
        _counted.lock(line.lineId, startedAt);
      }
    }
  }

  final String orderNumber;
  final String? receiptWarning;
  final PackingRules rules;

  /// Validate recognized products against the catalog of this order.
  final Map<int, CatalogProduct> catalog;

  final _lines = <int, OrderLine>{};
  final _lineByProduct = <int, int>{};
  final _extras = <int, int>{};
  final _open = <int, Discrepancy>{};
  int _nextDiscrepancyId;
  bool _verified;

  _Deposit? _deposit;
  final _counted = CountedUnits();
  DateTime? _lastFrame;
  DateTime _lastPackedAt;
  bool _reminded = false;
  int? _gapId;
  DateTime? _interruptedAt;

  // -- Read access ----------------------------------------------------------

  List<OrderLine> get lines => List.unmodifiable(_lines.values);
  OrderLine? lineForProduct(int productId) => _lines[_lineByProduct[productId]];
  List<Discrepancy> get openDiscrepancies => List.unmodifiable(_open.values);
  bool get hasPendingCheck => _deposit != null;
  bool get approaching => _deposit?.approachedAt != null;
  String? get detected => _deposit?.item.label;
  bool get canTrack => !_verified && _open.isEmpty && _interruptedAt == null;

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

  /// Keep a matching line locked even on a single hit. An idle sample
  /// contains no motion evidence and must not advance the transfer clock.
  void idleFrame(DateTime at, {int? productId}) {
    if (!canTrack || hasPendingCheck) return;
    _counted.observe(
      productId == null ? null : lineForProduct(productId)?.lineId,
      at,
    );
  }

  List<PackingEffect> observe(BagFrame frame, {Recognition? match}) {
    final now = frame.at;
    final last = _lastFrame;
    if (!canTrack || (last != null && !now.isAfter(last))) return const [];
    _lastFrame = now;
    final effects = <PackingEffect>[];
    final current = _deposit;
    if (match?.at != now) match = null;
    if (current != null) {
      if (now.difference(last!) > maxFrameGap ||
          (match != null && match.item != current.item)) {
        _review(effects);
      } else {
        _advance(current, frame, effects);
      }
    } else if (match != null) {
      final item = match.item;
      final line = _lines[item.lineId];
      final transfer = RimTransfer.start(frame, frame.regionBox(match.region));
      if (transfer == null ||
          (item.productId != null &&
              catalog[item.productId]?.label != item.label) ||
          (item.lineId != null &&
              (line == null ||
                  line.productId != item.productId ||
                  line.label != item.label))) {
        _review(effects);
      } else {
        _deposit = _Deposit(
          item,
          transfer,
          now,
          _counted.observe(item.lineId, now),
        );
      }
    } else {
      idleFrame(now);
    }
    _afterChange(now, effects);
    return effects;
  }

  void _advance(_Deposit deposit, BagFrame frame, List<PackingEffect> effects) {
    final now = frame.at;
    final since = deposit.approachedAt;
    final phase = deposit.transfer.advance(frame);
    if (phase == Motion.uncertain ||
        (phase == Motion.idle &&
            now.difference(deposit.startedAt) > rules.releaseDeadline) ||
        (since != null && now.difference(since) > rules.releaseDeadline)) {
      _review(effects);
      return;
    }
    if (phase == Motion.held || phase == Motion.idle) return;
    deposit.approachedAt ??= now;
    final item = deposit.item;
    final line = _lines[item.lineId];
    if (line == null || line.complete) {
      // No instance tracking after release. Require an explicit check even
      // when the packer appears to take the wrong item back out.
      _raise(
        line == null ? DiscrepancyKind.wrong : DiscrepancyKind.extra,
        line == null
            ? '${item.label} is not on this order'
            : 'Extra ${item.label}. Take one out.',
        effects,
        productId: item.productId,
        lineId: line?.lineId,
      );
    } else if (phase == Motion.inside) {
      if (deposit.duplicate) {
        _review(effects);
      } else {
        _deposit = null;
        _credit(line, now, effects);
      }
    }
  }

  void _review(List<PackingEffect> effects) {
    if (!_open.values.any((d) => d.kind == DiscrepancyKind.unknown)) {
      _raise(
        DiscrepancyKind.unknown,
        'Check bag. Which item did you pack?',
        effects,
      );
    }
  }

  void _restartObservation(List<PackingEffect> effects) {
    if (hasPendingCheck) _review(effects);
    _deposit = null;
    _lastFrame = null;
  }

  List<PackingEffect> tick(DateTime now) {
    if (!canTrack) return const [];
    final effects = <PackingEffect>[];
    if (hasPendingCheck && now.difference(_lastFrame!) > maxFrameGap) {
      _review(effects);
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
    _restartObservation(effects);
    if (now.difference(since) > rules.visibilityGapAfter && _gapId == null) {
      _gapId = _raise(
        DiscrepancyKind.visibilityGap,
        'The camera stopped. Check the bag before finishing.',
        effects,
      ).id;
    }
    _lastPackedAt = now;
    _afterChange(now, effects);
    return effects;
  }

  /// The packer requested a review of pending checks and missing lines.
  List<PackingEffect> finish(DateTime now) {
    if (_verified) return const [];
    final effects = <PackingEffect>[];
    _restartObservation(effects);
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
    _restartObservation(effects);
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
    if (d.kind == DiscrepancyKind.wrong || d.kind == DiscrepancyKind.extra) {
      // Older saved orders may have recorded an extra before review.
      final id = d.productId;
      if (id != null && _extras.containsKey(id)) {
        _setExtra(id, _extras[id]! - 1);
      }
    }
    _close(d, effects);
    _restartObservation(effects);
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
    _restartObservation(effects);
    _gapId = null;
    _afterChange(now, effects);
    return effects;
  }

  void _setExtra(int productId, int count) {
    if (count <= 0) {
      _extras.remove(productId);
    } else {
      _extras[productId] = count;
    }
  }

  /// Review is the only way to reverse a deposit before verification.
  List<PackingEffect> removeOne(int lineId, DateTime now) {
    final line = _lines[lineId];
    if (_verified || _open.isEmpty || line == null || line.packed == 0) {
      throw const CorrectionRejected('No packed unit to remove in Review');
    }
    final updated = line.withPacked(line.packed - 1);
    _lines[lineId] = updated;
    _counted.unlock(lineId);
    _lastPackedAt = now;
    _reminded = false;
    return [ItemRemoved(updated)];
  }

  void _credit(OrderLine line, DateTime now, List<PackingEffect> effects) {
    final updated = line.withPacked(line.packed + 1);
    _lines[line.lineId] = updated;
    _lastPackedAt = now;
    _counted.lock(line.lineId, now);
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

  void _afterChange(DateTime now, List<PackingEffect> effects) {
    if (_open.isNotEmpty) _deposit = null;
    _checkMissing(now, effects);
    _checkVerified(effects);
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
    if (_lines.values.every((l) => l.complete) &&
        _open.isEmpty &&
        !hasPendingCheck) {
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

class _Deposit {
  _Deposit(this.item, this.transfer, this.startedAt, this.duplicate);

  final ProductIdentity item;
  final RimTransfer transfer;
  final DateTime startedAt;
  final bool duplicate;
  DateTime? approachedAt;
}
