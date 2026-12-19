import 'package:material_ui/material_ui.dart';

import '../domain/catalog_index.dart';

/// The top three products with their scores, and the lead over second place.
class ShortlistView extends StatelessWidget {
  const ShortlistView({
    super.key,
    required this.shortlist,
    required this.labels,
    this.dense = false,
  });

  final Shortlist shortlist;
  final Map<int, String> labels;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    if (shortlist.matches.isEmpty) {
      return Text('No products in the index', style: text.bodySmall);
    }
    final lead = shortlist.lead;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, m) in shortlist.matches.indexed)
          Padding(
            padding: EdgeInsets.symmetric(vertical: dense ? 1 : 3),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  child: Text(
                    '${i + 1}',
                    style: text.labelMedium?.copyWith(color: scheme.outline),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        labels[m.productId] ?? 'Product ${m.productId}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: i == 0
                            ? text.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              )
                            : text.bodyMedium,
                      ),
                      const SizedBox(height: 2),
                      LinearProgressIndicator(
                        value: m.score.clamp(0, 1).toDouble(),
                        minHeight: 3,
                        color: i == 0 ? scheme.primary : scheme.outline,
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  m.score.toStringAsFixed(3),
                  style: text.labelMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        if (lead != null)
          Text(
            'Lead ${lead.toStringAsFixed(3)}',
            style: text.labelSmall?.copyWith(color: scheme.outline),
          ),
      ],
    );
  }
}
