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
