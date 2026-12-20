/// Evidence for the automatic packing rules in scripted tests.
/// Recognizing text alone cannot establish these observations.
class FrameObservation {
  const FrameObservation({
    required this.seq,
    required this.capturedAt,
    this.itemsInHands = const [],
    this.unknownItemInHands = false,
    this.handOverBag = false,
    this.bagVisible = true,
    this.viewBlocked = false,
  });

  /// Capture order within the active order. Observations are applied in
  /// `seq` order (see `FrameSequencer`).
  final int seq;
  final DateTime capturedAt;

  /// Catalog product IDs, one entry per physical item.
  final List<int> itemsInHands;
  final bool unknownItemInHands;
  final bool handOverBag;
  final bool bagVisible;
  final bool viewBlocked;

  bool get canSee => bagVisible && !viewBlocked;
}

/// Result of the second pass that reads an unknown package's label.
sealed class LabelOutcome {
  const LabelOutcome();
}

/// The label supports exactly one off-catalog line on the order.
final class LabelMatchedLine extends LabelOutcome {
  const LabelMatchedLine(this.lineId);
  final int lineId;
}

/// The label clearly shows a product or size absent from the whole order.
final class LabelNotOnOrder extends LabelOutcome {
  const LabelNotOnOrder(this.observed);

  /// Name and variant as read, for the on-screen warning.
  final String observed;
}

/// Unclear, conflicting between the two views, or the request failed.
final class LabelUnclear extends LabelOutcome {
  const LabelUnclear();
}
