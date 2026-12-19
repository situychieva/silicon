import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../domain/packing_view.dart';
import 'bag_camera.dart';
import 'packing_parts.dart';

/// Order header, then the bag camera and the remaining items: side by side
/// in landscape, camera on top in portrait.
class ChecklistScreen extends StatelessWidget {
  const ChecklistScreen({
    super.key,
    required this.view,
    required this.scale,
    this.preview,
    this.photos,
    this.onPacked,
  });
  final Widget? preview;
  final Map<int, Widget>? photos;
  final ValueChanged<int>? onPacked;

  final ChecklistView view;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return ColoredBox(
      color: PackColors.surface,
      child: SafeArea(
        minimum: EdgeInsets.fromLTRB(32 * s, 16 * s, 32 * s, 12 * s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OrderHeader(
              progress: view.progress,
              tone: PackTone.light,
              scale: s,
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: 26 * s, bottom: 14 * s),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final camera =
                        preview ??
                        BagCamera(
                          packed: view.packedUnits,
                          inHand: view.inHand,
                          scale: s,
                        );
                    final remaining = _RemainingPanel(
                      view: view,
                      scale: s,
                      photos: photos,
                      onPacked: onPacked,
                    );
                    if (isPortrait(constraints.biggest)) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(flex: 50, child: camera),
                          SizedBox(height: 20 * s),
                          Expanded(flex: 50, child: remaining),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 51, child: camera),
                        SizedBox(width: 40 * s),
                        Expanded(flex: 49, child: remaining),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Unfinished lines in receipt order. When they don't all fit, the last row
/// reads "+N more". Confirming items makes room for the next lines.
class _RemainingPanel extends StatelessWidget {
  const _RemainingPanel({
    required this.view,
    required this.scale,
    this.photos,
    this.onPacked,
  });
  final Map<int, Widget>? photos;
  final ValueChanged<int>? onPacked;

  final ChecklistView view;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final labelHeight = 36 * s;
    final captionHeight = 46 * s;
    final rowHeight = 56 * s;
    final moreHeight = 40 * s;
    final remaining = view.remaining;

    return LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxHeight - labelHeight - captionHeight;
        var shown = remaining;
        var hidden = 0;
        if (remaining.isNotEmpty && remaining.length * rowHeight > room) {
          final fit = ((room - moreHeight) / rowHeight).floor().clamp(
            0,
            remaining.length - 1,
          );
          shown = remaining.take(fit).toList();
          hidden = remaining.length - fit;
        }

        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: labelHeight,
              child: Row(
                children: [
                  Icon(
                    Icons.checklist_rounded,
                    size: 24 * s,
                    color: PackColors.muted,
                  ),
                  SizedBox(width: 10 * s),
                  Text(
                    'REMAINING',
                    style: TextStyle(
                      fontSize: 17 * s,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.8,
                      color: PackColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            for (var i = 0; i < shown.length; i++)
              _LineRow(
                key: ValueKey(shown[i].lineId),
                line: shown[i],
                photo: photos?[shown[i].lineId],
                onPacked: onPacked,
                height: rowHeight,
                divider: i < shown.length - 1 || hidden > 0,
                scale: s,
              ),
            if (hidden > 0)
              SizedBox(
                height: moreHeight,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '+$hidden more',
                    key: const Key('more-lines'),
                    style: TextStyle(
                      fontSize: 21 * s,
                      fontWeight: FontWeight.w600,
                      color: PackColors.muted,
                    ),
                  ),
                ),
              ),
            SizedBox(
              height: captionHeight,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _Caption(
                  view: view,
                  onPacked: onPacked,
                  scale: s,
                  overlay: false,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({
    super.key,
    required this.line,
    this.photo,
    this.onPacked,
    required this.height,
    required this.divider,
    required this.scale,
  });

  final Widget? photo;
  final ValueChanged<int>? onPacked;
  final ChecklistLine line;
  final double height;
  final bool divider;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final row = Container(
      height: height,
      decoration: divider
          ? const BoxDecoration(
              border: Border(bottom: BorderSide(color: PackColors.hairline)),
            )
          : null,
      child: Row(
        children: [
          if (photo != null)
            Padding(
              padding: EdgeInsets.only(right: 8 * s),
              child: SizedBox.square(dimension: 38 * s, child: photo),
            ),
          Expanded(
            child: Text(
              line.product.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 28 * s,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
                color: PackColors.ink,
              ),
            ),
          ),
          SizedBox(width: 12 * s),
          Text(
            '${line.packed}/${line.expected}',
            style: TextStyle(
              fontSize: 26 * s,
              color: PackColors.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (onPacked != null) ...[
            SizedBox(width: 10 * s),
            Icon(Icons.add_task, color: PackColors.brand, size: 24 * s),
          ],
        ],
      ),
    );
    if (onPacked == null) return row;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: () => onPacked!(line.lineId), child: row),
    );
  }
}

/// The checklist over a full-screen camera: order progress, the next
/// remaining lines and the caption on a dark card. Shows at most [maxLines]
/// lines so the camera stays visible; the rest read "+N more".
class ChecklistOverlay extends StatelessWidget {
  const ChecklistOverlay({
    super.key,
    required this.view,
    required this.scale,
    this.onPacked,
    this.maxLines = 3,
  });

  final ChecklistView view;
  final double scale;
  final ValueChanged<int>? onPacked;
  final int maxLines;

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
            SizedBox(height: 6 * s),
            for (final line in shown)
              Material(
                key: ValueKey(line.lineId),
                color: Colors.transparent,
                child: InkWell(
                  onTap: onPacked == null ? null : () => onPacked!(line.lineId),
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 3 * s),
                    child: Row(
                      children: [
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
                        if (onPacked != null) ...[
                          SizedBox(width: 8 * s),
                          Icon(
                            Icons.add_task,
                            color: PackColors.scanFrame,
                            size: 20 * s,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            if (hidden > 0)
              Text(
                '+$hidden more',
                key: const Key('more-lines'),
                style: TextStyle(
                  fontSize: 18 * s,
                  fontWeight: FontWeight.w600,
                  color: tone.foreground.withValues(alpha: .7),
                ),
              ),
            SizedBox(height: 6 * s),
            Align(
              alignment: Alignment.centerLeft,
              child: _Caption(
                view: view,
                onPacked: onPacked,
                scale: s,
                overlay: true,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption({
    required this.view,
    required this.onPacked,
    required this.scale,
    required this.overlay,
  });
  final ChecklistView view;
  final ValueChanged<int>? onPacked;
  final double scale;
  final bool overlay;

  @override
  Widget build(BuildContext context) {
    final id = view.suggestedLineId;
    final color = overlay ? PackColors.scanFrame : PackColors.caption;
    final text = Text(
      view.caption,
      key: ValueKey(view.caption),
      maxLines: id == null ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: (id != null || overlay ? 18 : 21) * scale,
        height: id == null ? null : 1.1,
        fontWeight: FontWeight.w700,
        color: color,
      ),
    );
    if (id == null || onPacked == null) {
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: text,
      );
    }
    return Semantics(
      button: true,
      hint: 'Confirm one packed item',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('confirm-suggestion-$id'),
          onTap: () => onPacked!(id),
          child: Row(
            children: [
              Icon(Icons.add_task, size: 24 * scale, color: color),
              SizedBox(width: 8 * scale),
              Expanded(child: text),
            ],
          ),
        ),
      ),
    );
  }
}
