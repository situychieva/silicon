import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../domain/packing_view.dart';
import 'packing_parts.dart';

/// The checklist over a full-screen camera: order progress, the next
/// remaining lines and the caption on a dark card. Shows at most [maxLines]
/// lines so the camera stays visible; the rest read "+N more".
class ChecklistOverlay extends StatelessWidget {
  const ChecklistOverlay({
    super.key,
    required this.view,
    required this.scale,
    this.onShowAll,
    this.maxLines = 3,
    this.photos = const {},
  });

  final ChecklistView view;
  final double scale;
  final VoidCallback? onShowAll;
  final int maxLines;
  final Map<int, Widget> photos;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    const tone = PackTone.overlay;
    final remaining = view.remaining;
    final shown = remaining.take(maxLines).toList();
    final hidden = remaining.length - shown.length;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(18 * s),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(18 * s, 4 * s, 18 * s, 12 * s),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OrderHeader(progress: view.progress, tone: tone, scale: s),
            if (view.receiptWarning case final warning?)
              _ReceiptWarning(warning),
            SizedBox(height: 6 * s),
            for (final line in shown)
              Padding(
                key: ValueKey(line.lineId),
                padding: EdgeInsets.symmetric(vertical: 3 * s),
                child: Row(
                  children: [
                    if (photos[line.lineId] case final photo?)
                      Padding(
                        padding: EdgeInsets.only(right: 8 * s),
                        child: SizedBox.square(dimension: 22 * s, child: photo),
                      ),
                    Expanded(
                      child: Text(
                        line.product.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 22 * s,
                          fontWeight: FontWeight.w700,
                          color: tone.foreground,
                        ),
                      ),
                    ),
                    SizedBox(width: 12 * s),
                    Text(
                      '${line.packed}/${line.expected}',
                      style: TextStyle(
                        fontSize: 20 * s,
                        color: tone.foreground.withValues(alpha: .7),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            if (hidden > 0)
              _MoreLines(
                hidden: hidden,
                onTap: onShowAll,
                color: PackColors.scanFrame,
                fontSize: 18 * s,
              ),
            SizedBox(height: 6 * s),
            Align(
              alignment: Alignment.centerLeft,
              child: _Caption(view: view, scale: s),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReceiptWarning extends StatelessWidget {
  const _ReceiptWarning(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: PackColors.missing,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 20,
            color: PackColors.onMissing,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              message,
              style: const TextStyle(
                color: PackColors.onMissing,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _MoreLines extends StatelessWidget {
  const _MoreLines({
    required this.hidden,
    required this.onTap,
    required this.color,
    required this.fontSize,
  });
  final int hidden;
  final VoidCallback? onTap;
  final Color color;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    hint: 'Show all remaining items',
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              Text(
                '+$hidden more',
                key: const Key('more-lines'),
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.expand_more, color: color),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A scrollable view of the same order. Keep full names and sizes visible
/// here even when the camera layout has to abbreviate them.
class RemainingItemsSheet extends StatelessWidget {
  const RemainingItemsSheet({super.key, required this.view});
  final ChecklistView view;

  @override
  Widget build(BuildContext context) {
    final lines = view.remaining;
    final progress = view.progress;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Remaining items',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Text('${progress.packed}/${progress.expected} packed'),
                IconButton(
                  tooltip: 'Close checklist',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (view.receiptWarning case final warning?)
              _ReceiptWarning(warning),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: lines.length,
                itemBuilder: (context, index) {
                  final line = lines[index];
                  return ListTile(
                    key: ValueKey('remaining-${line.lineId}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(line.product.displayName),
                    trailing: Text('${line.packed}/${line.expected}'),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption({required this.view, required this.scale});
  final ChecklistView view;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: Text(
        view.caption,
        key: ValueKey(view.caption),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 18 * scale,
          fontWeight: FontWeight.w700,
          color: PackColors.scanFrame,
        ),
      ),
    );
  }
}
