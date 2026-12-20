import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Font family of the website's display face, bundled for the wordmark.
const packDisplayFont = 'Bricolage Grotesque';

/// The PackCheck mark from the website (`assets/branding/packcheck_mark.svg`):
/// four ink strokes crossing in an eight-spoke star.
///
/// [progress] draws the spokes out from the centre (`0.0` to `1.0`) for the
/// splash animation; the default is the finished mark.
class PackLogoMark extends StatelessWidget {
  const PackLogoMark({
    super.key,
    required this.size,
    this.color = PackColors.logoInk,
    this.progress = 1.0,
    this.semanticLabel,
  });

  final double size;
  final Color color;
  final double progress;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final painted = CustomPaint(
      size: Size.square(size),
      painter: _PackLogoMarkPainter(
        color: color,
        progress: progress.clamp(0.0, 1.0),
      ),
    );
    if (semanticLabel == null) return painted;
    return Semantics(label: semanticLabel, image: true, child: painted);
  }
}

/// The app icon as a rounded tile: the PackCheck takeout-bag mascot holding
/// fries and a checked receipt on paper yellow (`assets/images/app_icon.png`,
/// rendered by `tool/generate_brand_assets.sh`).
class PackLogoBadge extends StatelessWidget {
  const PackLogoBadge({super.key, this.size = 76, this.showShadow = true});

  final double size;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: PackColors.paper,
        borderRadius: BorderRadius.circular(size * 0.225),
        boxShadow: showShadow
            ? [
                BoxShadow(
                  color: PackColors.logoInk.withValues(alpha: 0.14),
                  blurRadius: size * 0.2,
                  spreadRadius: -size * 0.04,
                  offset: Offset(0, size * 0.08),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.225),
        child: Image.asset(
          'assets/images/app_icon.png',
          width: size,
          height: size,
          filterQuality: FilterQuality.medium,
          semanticLabel: 'PackCheck logo',
        ),
      ),
    );
  }
}

/// The website's wordmark: lowercase "packcheck" in Bricolage Grotesque
/// ExtraBold with the mark after it, tilted 3° counter-clockwise.
///
/// At `scale: 1` the type is 32 logical pixels, the size of the site header.
/// [markTurns] and [markProgress] animate the trailing mark on the splash.
class PackLogo extends StatelessWidget {
  const PackLogo({
    super.key,
    this.scale = 1.0,
    this.color = PackColors.logoInk,
    this.markTurns = 0.0,
    this.markProgress = 1.0,
  });

  final double scale;
  final Color color;
  final double markTurns;
  final double markProgress;

  @override
  Widget build(BuildContext context) {
    final fontSize = 32 * scale;
    return Semantics(
      label: 'PackCheck',
      excludeSemantics: true,
      child: Transform.rotate(
        angle: -3 * math.pi / 180,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'packcheck',
              style: TextStyle(
                fontFamily: packDisplayFont,
                fontWeight: FontWeight.w800,
                fontSize: fontSize,
                height: 1.0,
                letterSpacing: -0.055 * fontSize,
                color: color,
              ),
            ),
            SizedBox(width: 0.18 * fontSize),
            Padding(
              padding: EdgeInsets.only(top: 0.15 * fontSize),
              child: Transform.rotate(
                angle: markTurns * 2 * math.pi,
                child: PackLogoMark(
                  size: 0.8 * fontSize,
                  color: color,
                  progress: markProgress,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PackLogoMarkPainter extends CustomPainter {
  const _PackLogoMarkPainter({required this.color, required this.progress});

  final Color color;
  final double progress;

  // Spoke ends in the 40-unit viewBox of `packcheck_mark.svg`.
  static const _spokes = [
    (Offset(20, 2), Offset(20, 38)),
    (Offset(2, 20), Offset(38, 20)),
    (Offset(7, 7), Offset(33, 33)),
    (Offset(7, 33), Offset(33, 7)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final dim = math.min(size.width, size.height);
    if (dim <= 0 || progress <= 0) return;
    final unit = dim / 40;
    final origin = Offset((size.width - dim) / 2, (size.height - dim) / 2);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.8 * unit
      ..strokeCap = StrokeCap.butt;

    const centre = Offset(20, 20);
    Offset at(Offset p) => origin + p * unit;
    for (var i = 0; i < _spokes.length; i++) {
      final (a, b) = _spokes[i];
      // Subtle per-spoke stagger when animating in; identical at progress == 1.
      final double local;
      if (progress >= 1.0) {
        local = 1.0;
      } else {
        final start = i * 0.12;
        const span = 0.64;
        final raw = ((progress - start) / span).clamp(0.0, 1.0);
        local = Curves.easeOutCubic.transform(raw);
      }
      if (local <= 0) continue;
      final from = Offset.lerp(centre, a, local)!;
      final to = Offset.lerp(centre, b, local)!;
      canvas.drawLine(at(from), at(to), paint);
    }
  }

  @override
  bool shouldRepaint(_PackLogoMarkPainter old) =>
      old.color != color || old.progress != progress;
}
