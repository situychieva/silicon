import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../domain/packing_view.dart';

export '../../../app/brand_logo.dart'
    show PackLogo, PackLogoBadge, PackLogoMark;

/// The packing design is drawn for an iPhone in landscape (852 × 393 pt),
/// and turned for portrait (393 × 852 pt). Sizes on the packing screen are
/// multiplied by this factor so the layout keeps its proportions on smaller
/// phones, iPads and the simulator.
double packScaleFor(Size size) {
  final (width, height) = isPortrait(size) ? (393, 852) : (852, 393);
  return math.min(size.width / width, size.height / height).clamp(0.6, 2.0);
}

/// Packing screens stack their two halves when taller than wide.
bool isPortrait(Size size) => size.height > size.width;

/// Foreground and accent colors for one packing screen background.
@immutable
class PackTone {
  const PackTone({
    required this.background,
    required this.foreground,
    required this.track,
    required this.hairline,
  });

  final Color background;
  final Color foreground;

  /// Empty progress segments.
  final Color track;

  /// Line under the order header.
  final Color hairline;

  static const light = PackTone(
    background: PackColors.surface,
    foreground: PackColors.ink,
    track: PackColors.track,
    hairline: PackColors.hairline,
  );

  static const wrong = PackTone(
    background: PackColors.wrong,
    foreground: Colors.white,
    track: Color(0x4DFFFFFF),
    hairline: Color(0x40FFFFFF),
  );

  static const missing = PackTone(
    background: PackColors.missing,
    foreground: PackColors.onMissing,
    track: Color(0x402A1A0B),
    hairline: Color(0x332A1A0B),
  );

  /// A dark card over the full-screen camera.
  static const overlay = PackTone(
    background: Color(0xB3000000),
    foreground: Colors.white,
    track: Color(0x4DFFFFFF),
    hairline: Color(0x40FFFFFF),
  );

  static const verified = PackTone(
    background: PackColors.correct,
    foreground: Colors.white,
    track: Color(0x4DFFFFFF),
    hairline: Color(0x40FFFFFF),
  );
}

/// "Order #1042 · 1/3 packed ▬▬▬" with a hairline under it.
class OrderHeader extends StatelessWidget {
  const OrderHeader({
    super.key,
    required this.progress,
    required this.tone,
    required this.scale,
  });

  final OrderProgress progress;
  final PackTone tone;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final style = TextStyle(
      color: tone.foreground,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.3,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Too narrow for one line (portrait): the bar goes underneath.
        final stacked = constraints.maxWidth < 600 * s;
        final bar = SegmentedProgress(
          packed: progress.packed,
          total: progress.expected,
          fill: tone.foreground,
          track: tone.track,
          scale: s,
          width: stacked ? constraints.maxWidth : null,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 52 * s,
              child: Row(
                children: [
                  Icon(
                    Icons.receipt_long_outlined,
                    size: 26 * s,
                    color: tone.foreground,
                  ),
                  SizedBox(width: 12 * s),
                  Expanded(
                    child: Text(
                      'Order #${progress.orderNumber}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style.copyWith(fontSize: 23 * s),
                    ),
                  ),
                  SizedBox(width: 16 * s),
                  Text(
                    '${progress.packed}/${progress.expected} packed',
                    key: const Key('order-progress'),
                    style: style.copyWith(
                      fontSize: 21 * s,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (!stacked) ...[SizedBox(width: 18 * s), bar],
                ],
              ),
            ),
            if (stacked)
              Padding(
                padding: EdgeInsets.only(bottom: 12 * s),
                child: Align(alignment: Alignment.centerLeft, child: bar),
              ),
            Container(height: 1, color: tone.hairline),
          ],
        );
      },
    );
  }
}

/// One pill per expected unit, like the design. Large orders switch to a
/// continuous bar so the header keeps its width.
class SegmentedProgress extends StatelessWidget {
  const SegmentedProgress({
    super.key,
    required this.packed,
    required this.total,
    required this.fill,
    required this.track,
    required this.scale,
    this.width,
  });

  /// Above this many units the bar is continuous.
  static const maxSegments = 12;

  final int packed;
  final int total;
  final Color fill;
  final Color track;
  final double scale;

  /// Room for the bar. Defaults to the design's 230 pt.
  final double? width;

  @override
  Widget build(BuildContext context) {
    if (total <= 0) return const SizedBox.shrink();
    final s = scale;
    final height = 8 * s;
    final budget = this.width ?? 230 * s;
    final radius = BorderRadius.circular(height);
    if (total > maxSegments) {
      return SizedBox(
        width: budget,
        height: height,
        child: ClipRRect(
          borderRadius: radius,
          child: LinearProgressIndicator(
            value: packed / total,
            minHeight: height,
            color: fill,
            backgroundColor: track,
          ),
        ),
      );
    }
    final gap = 6 * s;
    final width = math.min(41 * s, (budget - gap * (total - 1)) / total);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < total; i++) ...[
          if (i > 0) SizedBox(width: gap),
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: i < packed ? fill : track,
              borderRadius: radius,
            ),
          ),
        ],
      ],
    );
  }
}

/// Text that shrinks until it fits in [maxLines], for headlines that carry
/// product names of any length.
class FitText extends StatelessWidget {
  const FitText(
    this.text, {
    super.key,
    required this.style,
    this.maxLines = 2,
    this.minFontSize = 20,
  });

  final String text;
  final TextStyle style;
  final int maxLines;
  final double minFontSize;

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    // Measure with the font the Text below will actually use.
    final style = DefaultTextStyle.of(context).style.merge(this.style);
    return LayoutBuilder(
      builder: (context, constraints) {
        var size = style.fontSize ?? 14;
        while (size > minFontSize) {
          final painter = TextPainter(
            text: TextSpan(
              text: text,
              style: style.copyWith(fontSize: size),
            ),
            maxLines: maxLines,
            textDirection: direction,
            textScaler: textScaler,
          )..layout(maxWidth: constraints.maxWidth);
          final fits = !painter.didExceedMaxLines;
          painter.dispose();
          if (fits) break;
          size = math.max(minFontSize, size - 2);
        }
        return Text(
          text,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(fontSize: size),
        );
      },
    );
  }
}

/// The product's packaging photo, or a category icon when there is none
/// (off-catalog items and the fake demo).
class ProductArt extends StatelessWidget {
  const ProductArt({
    super.key,
    required this.product,
    required this.color,
    required this.size,
  });

  final ProductRef product;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.14),
      ),
      child: Icon(iconForCategory(product.category), size: size * 0.55),
    );
    final url = product.imageUrl;
    return IconTheme.merge(
      data: IconThemeData(color: color),
      child: url == null
          ? fallback
          : Image.network(
              url.toString(),
              width: size,
              height: size,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

IconData iconForCategory(String? category) {
  final c = category?.toLowerCase() ?? '';
  if (c.contains('drink') || c.contains('beverage')) {
    return Icons.local_drink_rounded;
  }
  if (c.contains('burger') || c.contains('sandwich')) {
    return Icons.lunch_dining_rounded;
  }
  if (c.contains('pizza')) return Icons.local_pizza_rounded;
  if (c.contains('dessert') || c.contains('sweet')) {
    return Icons.icecream_rounded;
  }
  if (c.contains('side') || c.contains('snack')) return Icons.fastfood_rounded;
  return Icons.takeout_dining_rounded;
}

/// "Drinks" → "DRINK", for alert labels such as "WRONG DRINK".
String? categoryNoun(String? category) {
  final c = category?.trim().toUpperCase();
  if (c == null || c.isEmpty) return null;
  String drop(int n) => c.substring(0, c.length - n);
  if (c.length > 4 && c.endsWith('IES')) return '${drop(3)}Y';
  for (final suffix in ['SHES', 'CHES', 'XES', 'SSES']) {
    if (c.endsWith(suffix)) return drop(2);
  }
  if (c.length > 3 && c.endsWith('S') && !c.endsWith('SS')) return drop(1);
  return c;
}
