import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../domain/packing_view.dart';
import 'packing_parts.dart';

/// Full-bleed screen with a big headline: wrong, extra and missing item
/// alerts, the final check and the verified order.
class StatusScreen extends StatelessWidget {
  const StatusScreen({
    super.key,
    required this.tone,
    required this.progress,
    required this.labelIcon,
    required this.label,
    required this.title,
    required this.subtitle,
    required this.visual,
    required this.scale,
  });

  factory StatusScreen.alert(AlertView view, {required double scale}) {
    final name = view.product.displayName;
    final (tone, icon, label, title, subtitle) = switch (view.kind) {
      AlertKind.wrong => (
        PackTone.wrong,
        Icons.warning_amber_rounded,
        'WRONG ${categoryNoun(view.product.category) ?? 'ITEM'}',
        'Put $name back',
        'Expected ${view.expected?.displayName ?? 'another item'}',
      ),
      AlertKind.extra => (
        PackTone.wrong,
        Icons.warning_amber_rounded,
        'EXTRA ITEM',
        'Take out $name',
        'The order already has enough',
      ),
      AlertKind.missing => (
        PackTone.missing,
        Icons.volume_up_outlined,
        'MISSING ITEM',
        'Add $name',
        'Keep the bag open',
      ),
    };
    return StatusScreen(
      key: const Key('alert-screen'),
      tone: tone,
      progress: view.progress,
      labelIcon: icon,
      label: label,
      title: title,
      subtitle: subtitle,
      visual: ProductArt(
        product: view.product,
        color: tone.foreground,
        size: 190 * scale,
      ),
      scale: scale,
    );
  }

  factory StatusScreen.finalCheck(
    FinalCheckView view, {
    required double scale,
  }) => StatusScreen(
    key: const Key('final-check-screen'),
    tone: PackTone.light,
    progress: view.progress,
    labelIcon: Icons.hourglass_empty_rounded,
    label: 'FINAL CHECK',
    title: 'Checking order…',
    subtitle: 'Wait before sealing',
    visual: Icon(
      Icons.schedule_rounded,
      size: 180 * scale,
      color: PackColors.ink,
    ),
    scale: scale,
  );

  factory StatusScreen.verified(VerifiedView view, {required double scale}) =>
      StatusScreen(
        key: const Key('verified-screen'),
        tone: PackTone.verified,
        progress: view.progress,
        labelIcon: Icons.check_circle_outline_rounded,
        label: 'READY FOR DELIVERY',
        title: 'Order verified',
        subtitle: 'You can seal the bag',
        visual: Icon(
          Icons.check_rounded,
          size: 200 * scale,
          color: Colors.white,
        ),
        scale: scale,
      );

  final PackTone tone;
  final OrderProgress progress;
  final IconData labelIcon;
  final String label;
  final String title;
  final String subtitle;
  final Widget visual;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final fg = tone.foreground;
    return ColoredBox(
      color: tone.background,
      child: SafeArea(
        minimum: EdgeInsets.fromLTRB(32 * s, 16 * s, 32 * s, 12 * s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OrderHeader(progress: progress, tone: tone, scale: s),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final portrait = isPortrait(constraints.biggest);
                  final text = ConstrainedBox(
                    // Two big lines, like the design, rather than one long
                    // one.
                    constraints: BoxConstraints(maxWidth: 440 * s),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(labelIcon, size: 24 * s, color: fg),
                            SizedBox(width: 10 * s),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 17 * s,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.6,
                                  color: fg,
                                ),
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 6 * s),
                        FitText(
                          title,
                          minFontSize: 32 * s,
                          maxLines: portrait ? 3 : 2,
                          style: TextStyle(
                            fontSize: 76 * s,
                            fontWeight: FontWeight.w800,
                            height: 1.02,
                            letterSpacing: -2,
                            color: fg,
                          ),
                        ),
                        SizedBox(height: 14 * s),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 24 * s, color: fg),
                        ),
                      ],
                    ),
                  );
                  if (portrait) {
                    // Picture on top, words underneath.
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: visual,
                          ),
                        ),
                        SizedBox(height: 16 * s),
                        Align(alignment: Alignment.centerLeft, child: text),
                        SizedBox(height: 24 * s),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: text,
                        ),
                      ),
                      SizedBox(width: 24 * s),
                      SizedBox(
                        width: 220 * s,
                        child: Center(child: visual),
                      ),
                    ],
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
