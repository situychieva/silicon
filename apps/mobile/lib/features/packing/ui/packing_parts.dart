import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../domain/packing_view.dart';

/// The packing design is drawn for an iPhone in landscape (852 × 393 pt).
/// Sizes on the packing screen are multiplied by this factor so the layout
/// keeps its proportions on smaller phones, iPads and the simulator.
double packScaleFor(Size size) =>
    math.min(size.width / 852, size.height / 393).clamp(0.6, 2.0);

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
              SizedBox(width: 18 * s),
              SegmentedProgress(
                packed: progress.packed,
                total: progress.expected,
                fill: tone.foreground,
                track: tone.track,
                scale: s,
              ),
            ],
          ),
        ),
        Container(height: 1, color: tone.hairline),
      ],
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
  });

  /// Above this many units the bar is continuous.
  static const maxSegments = 12;

  final int packed;
  final int total;
  final Color fill;
  final Color track;
  final double scale;

  @override
  Widget build(BuildContext context) {
    if (total <= 0) return const SizedBox.shrink();
    final s = scale;
    final height = 8 * s;
    final budget = 230 * s;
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

/// Box-and-check mark followed by "PackCheck".
class PackLogo extends StatelessWidget {
  const PackLogo({
    super.key,
    required this.scale,
    this.textColor = PackColors.ink,
    this.markColor = PackColors.brand,
  });

  final double scale;
  final Color textColor;
  final Color markColor;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: Size.square(30 * s),
          painter: _LogoMarkPainter(markColor),
        ),
        SizedBox(width: 10 * s),
        Text(
          'PackCheck',
          style: TextStyle(
            fontSize: 25 * s,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
            color: textColor,
          ),
        ),
      ],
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

/// Box outline with a check mark at its corner.
class _LogoMarkPainter extends CustomPainter {
  const _LogoMarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.09
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void polyline(List<(double, double)> points) {
      final (x0, y0) = points.first;
      final path = Path()..moveTo(x0 * size.width, y0 * size.height);
      for (final (x, y) in points.skip(1)) {
        path.lineTo(x * size.width, y * size.height);
      }
      canvas.drawPath(path, paint);
    }

    // Outline, open at the bottom right for the check.
    polyline([
      (0.88, 0.52),
      (0.88, 0.28),
      (0.5, 0.08),
      (0.12, 0.28),
      (0.12, 0.72),
      (0.5, 0.92),
    ]);
    // Inner edges.
    polyline([(0.12, 0.28), (0.5, 0.48), (0.88, 0.28)]);
    polyline([(0.5, 0.48), (0.5, 0.92)]);
    // Tape across the lid.
    polyline([(0.31, 0.18), (0.69, 0.38)]);
    // Check.
    polyline([(0.62, 0.8), (0.73, 0.9), (0.95, 0.64)]);
  }

  @override
  bool shouldRepaint(_LogoMarkPainter oldDelegate) =>
      oldDelegate.color != color;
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
