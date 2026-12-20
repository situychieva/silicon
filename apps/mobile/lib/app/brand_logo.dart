import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// PackCheck HoReCa takeout paper bag with a culinary serving cloche, verified
/// checkmark, and optional AI-vision viewfinder brackets, scan laser, and pulse
/// ring.
///
/// With default parameters, renders the completed static brand mark.
/// Pass the animation progress parameters to choreograph the launch reveal.
class PackLogoMark extends StatelessWidget {
  const PackLogoMark({
    super.key,
    required this.size,
    this.color = PackColors.brand,
    this.clocheColor,
    this.checkColor,
    this.bracketColor = PackColors.scanFrame,
    this.showBrackets = false,
    this.showFills = true,
    this.bagProgress = 1.0,
    this.clocheProgress = 1.0,
    this.fillOpacity = 1.0,
    this.bracketProgress = 1.0,
    this.scanProgress = 0.0,
    this.checkProgress = 1.0,
    this.pulseProgress = 0.0,
    this.semanticLabel,
  });

  /// Default warm culinary gold for the HoReCa cloche on dark/emerald surfaces.
  static const defaultClocheOnDark = Color(0xFFFFCA4B);

  /// Default warm amber for the HoReCa cloche on light surfaces.
  static const defaultClocheOnLight = Color(0xFFE58E0B);

  final double size;
  final Color color;
  final Color? clocheColor;
  final Color? checkColor;
  final Color bracketColor;
  final bool showBrackets;
  final bool showFills;

  /// Draw-on progress for the takeout paper bag and handle (`0.0` to `1.0`).
  final double bagProgress;

  /// Draw-on progress for the HoReCa serving cloche inside the bag (`0.0` to `1.0`).
  final double clocheProgress;

  /// Opacity multiplier for the subtle bag and dome tint fills (`0.0` to `1.0`).
  final double fillOpacity;

  /// Lock-in progress for the AI viewfinder brackets (`0.0` to `1.0`).
  final double bracketProgress;

  /// Top-to-bottom progress of the AI scan sweep beam (`0.0` to `1.0`).
  final double scanProgress;

  /// Draw-on progress for the verified checkmark (`0.0` to `1.0`).
  final double checkProgress;

  /// Expansion progress for the verification ripple ring (`0.0` to `1.0`).
  final double pulseProgress;

  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final painted = CustomPaint(
      size: Size.square(size),
      painter: _PackLogoMarkPainter(
        color: color,
        clocheColor: clocheColor ?? defaultClocheOnLight,
        checkColor: checkColor ?? color,
        bracketColor: bracketColor,
        showBrackets: showBrackets,
        showFills: showFills,
        bagProgress: bagProgress.clamp(0.0, 1.0),
        clocheProgress: clocheProgress.clamp(0.0, 1.0),
        fillOpacity: fillOpacity.clamp(0.0, 1.0),
        bracketProgress: bracketProgress.clamp(0.0, 1.0),
        scanProgress: scanProgress.clamp(0.0, 1.0),
        checkProgress: checkProgress.clamp(0.0, 1.0),
        pulseProgress: pulseProgress.clamp(0.0, 1.0),
      ),
    );
    if (semanticLabel == null) return painted;
    return Semantics(label: semanticLabel, image: true, child: painted);
  }
}

/// Rounded emerald-gradient app icon emblem matching the native app icon.
class PackLogoBadge extends StatelessWidget {
  const PackLogoBadge({
    super.key,
    this.size = 76,
    this.showBrackets = true,
    this.showShadow = true,
    this.bagProgress = 1.0,
    this.clocheProgress = 1.0,
    this.fillOpacity = 1.0,
    this.bracketProgress = 1.0,
    this.scanProgress = 0.0,
    this.checkProgress = 1.0,
    this.pulseProgress = 0.0,
  });

  final double size;
  final bool showBrackets;
  final bool showShadow;
  final double bagProgress;
  final double clocheProgress;
  final double fillOpacity;
  final double bracketProgress;
  final double scanProgress;
  final double checkProgress;
  final double pulseProgress;

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.24;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0E9873), PackColors.brand, Color(0xFF064A3B)],
          stops: [0.0, 0.5, 1.0],
        ),
        boxShadow: showShadow
            ? [
                BoxShadow(
                  color: PackColors.brand.withValues(alpha: 0.20),
                  blurRadius: size * 0.24,
                  spreadRadius: -size * 0.04,
                  offset: Offset(0, size * 0.09),
                ),
              ]
            : null,
      ),
      child: Center(
        child: PackLogoMark(
          size: size * 0.88,
          color: Colors.white,
          clocheColor: PackLogoMark.defaultClocheOnDark,
          checkColor: PackColors.scanFrame,
          bracketColor: PackColors.logoOnDark,
          showBrackets: showBrackets,
          bagProgress: bagProgress,
          clocheProgress: clocheProgress,
          fillOpacity: fillOpacity,
          bracketProgress: bracketProgress,
          scanProgress: scanProgress,
          checkProgress: checkProgress,
          pulseProgress: pulseProgress,
          semanticLabel: 'PackCheck logo',
        ),
      ),
    );
  }
}

/// HoReCa takeout-bag-and-check mark paired with the "PackCheck" wordmark.
class PackLogo extends StatelessWidget {
  const PackLogo({
    super.key,
    this.scale = 1.0,
    this.textColor = PackColors.ink,
    this.accentColor,
    this.markColor = PackColors.brand,
    this.clocheColor,
    this.checkColor,
  });

  final double scale;
  final Color textColor;
  final Color? accentColor;
  final Color markColor;
  final Color? clocheColor;
  final Color? checkColor;

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final resolvedAccent = accentColor ?? markColor;
    final isDarkSurface = textColor.computeLuminance() > 0.5;
    final baseStyle = TextStyle(
      fontSize: 25 * s,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.6,
      color: textColor,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PackLogoMark(
          size: 32 * s,
          color: markColor,
          clocheColor:
              clocheColor ??
              (isDarkSurface
                  ? PackLogoMark.defaultClocheOnDark
                  : PackLogoMark.defaultClocheOnLight),
          checkColor: checkColor ?? markColor,
        ),
        SizedBox(width: 10 * s),
        Text.rich(
          TextSpan(
            style: baseStyle,
            children: [
              const TextSpan(text: 'Pack'),
              TextSpan(
                text: 'Check',
                style: TextStyle(color: resolvedAccent),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PackLogoMarkPainter extends CustomPainter {
  const _PackLogoMarkPainter({
    required this.color,
    required this.clocheColor,
    required this.checkColor,
    required this.bracketColor,
    required this.showBrackets,
    required this.showFills,
    required this.bagProgress,
    required this.clocheProgress,
    required this.fillOpacity,
    required this.bracketProgress,
    required this.scanProgress,
    required this.checkProgress,
    required this.pulseProgress,
  });

  final Color color;
  final Color clocheColor;
  final Color checkColor;
  final Color bracketColor;
  final bool showBrackets;
  final bool showFills;
  final double bagProgress;
  final double clocheProgress;
  final double fillOpacity;
  final double bracketProgress;
  final double scanProgress;
  final double checkProgress;
  final double pulseProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final dim = math.min(size.width, size.height);
    if (dim <= 0) return;

    // Expanding confirmation pulse ring behind the emblem.
    if (pulseProgress > 0.0 && pulseProgress < 1.0) {
      final eased = Curves.easeOutCubic.transform(pulseProgress);
      final ringAlpha = ((1.0 - pulseProgress) * 0.48).clamp(0.0, 1.0);
      final ringRadius = dim * (0.34 + 0.34 * eased);
      final ringPaint = Paint()
        ..color = checkColor.withValues(alpha: ringAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = dim * (0.022 * (1.0 - 0.55 * eased));
      canvas.drawCircle(
        Offset(size.width * 0.5, size.height * 0.5),
        ringRadius,
        ringPaint,
      );
    }

    // Optional AI viewfinder corner brackets framing the takeout bag.
    if (showBrackets && bracketProgress > 0.0) {
      _paintBrackets(canvas, size, dim);
    }

    // Bag + cloche + check coordinate transform inside the canvas.
    final emblemScale = showBrackets ? 0.65 : 0.92;
    final emblemDim = dim * emblemScale;
    // Slight horizontal optical nudge (-0.035) balances the checkmark tip on the right.
    final originX = (size.width - emblemDim) * 0.5 - emblemDim * 0.035;
    final originY = (size.height - emblemDim) * 0.5 + emblemDim * 0.01;

    Offset p(double x, double y) => Offset(
      originX + (x / 100.0) * emblemDim,
      originY + (y / 100.0) * emblemDim,
    );

    // Subtle frosted paper bag body fill.
    if (showFills && fillOpacity > 0.0) {
      final bagFillPath = Path()
        ..moveTo(p(24, 26).dx, p(24, 26).dy)
        ..lineTo(p(76, 26).dx, p(76, 26).dy)
        ..quadraticBezierTo(
          p(79, 26).dx,
          p(79, 26).dy,
          p(79.4, 29).dx,
          p(79.4, 29).dy,
        )
        ..lineTo(p(82.8, 54).dx, p(82.8, 54).dy)
        ..lineTo(p(54, 86).dx, p(54, 86).dy)
        ..lineTo(p(22, 86).dx, p(22, 86).dy)
        ..quadraticBezierTo(
          p(15, 86).dx,
          p(15, 86).dy,
          p(15.8, 79).dx,
          p(15.8, 79).dy,
        )
        ..lineTo(p(20.6, 29).dx, p(20.6, 29).dy)
        ..quadraticBezierTo(
          p(21, 26).dx,
          p(21, 26).dy,
          p(24, 26).dx,
          p(24, 26).dy,
        )
        ..close();

      canvas.drawPath(
        bagFillPath,
        Paint()
          ..color = color.withValues(alpha: 0.13 * fillOpacity)
          ..style = PaintingStyle.fill,
      );
    }

    // HoReCa takeout paper bag contour + arched twisted-paper handle.
    if (bagProgress > 0.0) {
      final bagPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = emblemDim * 0.068
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final bagBody = Path()
        ..moveTo(p(82.8, 53).dx, p(82.8, 53).dy)
        ..lineTo(p(79.4, 30).dx, p(79.4, 30).dy)
        ..quadraticBezierTo(
          p(79, 26).dx,
          p(79, 26).dy,
          p(75, 26).dx,
          p(75, 26).dy,
        )
        ..lineTo(p(25, 26).dx, p(25, 26).dy)
        ..quadraticBezierTo(
          p(21, 26).dx,
          p(21, 26).dy,
          p(20.6, 30).dx,
          p(20.6, 30).dy,
        )
        ..lineTo(p(15.8, 78).dx, p(15.8, 78).dy)
        ..quadraticBezierTo(
          p(15, 86).dx,
          p(15, 86).dy,
          p(23, 86).dx,
          p(23, 86).dy,
        )
        ..lineTo(p(52, 86).dx, p(52, 86).dy);

      final handle = Path()
        ..moveTo(p(35.5, 26).dx, p(35.5, 26).dy)
        ..cubicTo(
          p(35.5, 8.5).dx,
          p(35.5, 8.5).dy,
          p(64.5, 8.5).dx,
          p(64.5, 8.5).dy,
          p(64.5, 26).dx,
          p(64.5, 26).dy,
        );

      final bodyT = (bagProgress / 0.80).clamp(0.0, 1.0);
      final handleT = ((bagProgress - 0.36) / 0.64).clamp(0.0, 1.0);

      _drawPartialPath(canvas, bagBody, bagPaint, bodyT);
      if (handleT > 0.0) {
        _drawPartialPath(canvas, handle, bagPaint, handleT);
      }
    }

    // Warm HoReCa serving cloche (dome + finial + platter) inside the bag.
    if (clocheProgress > 0.0) {
      final domeRect = Rect.fromCenter(
        center: p(48.5, 57.5),
        width: emblemDim * 0.29,
        height: emblemDim * 0.29,
      );

      if (showFills && fillOpacity > 0.0) {
        final domeFillOpacity = (fillOpacity * clocheProgress).clamp(0.0, 1.0);
        final domeFill = Path()
          ..arcTo(domeRect, math.pi, math.pi, false)
          ..close();
        canvas.drawPath(
          domeFill,
          Paint()
            ..color = clocheColor.withValues(alpha: 0.20 * domeFillOpacity)
            ..style = PaintingStyle.fill,
        );
      }

      final clochePaint = Paint()
        ..color = clocheColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = emblemDim * 0.054
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final platterT = (clocheProgress / 0.55).clamp(0.0, 1.0);
      final domeT = ((clocheProgress - 0.15) / 0.70).clamp(0.0, 1.0);
      final knobT = ((clocheProgress - 0.65) / 0.35).clamp(0.0, 1.0);

      final platter = Path()
        ..moveTo(p(30, 63).dx, p(30, 63).dy)
        ..lineTo(p(66.5, 63).dx, p(66.5, 63).dy);
      _drawPartialPath(canvas, platter, clochePaint, platterT);

      if (domeT > 0.0) {
        final dome = Path()..arcTo(domeRect, math.pi, math.pi, false);
        _drawPartialPath(canvas, dome, clochePaint, domeT);
      }

      if (knobT > 0.0) {
        final knobScale = Curves.easeOutBack.transform(knobT).clamp(0.0, 1.15);
        canvas.drawCircle(
          p(48.5, 38.5),
          emblemDim * 0.031 * knobScale,
          Paint()
            ..color = clocheColor
            ..style = PaintingStyle.fill,
        );
      }
    }

    // AI vision scan sweep laser across the viewfinder frame.
    if (scanProgress > 0.0 && scanProgress < 1.0) {
      _paintScanBeam(canvas, size, dim);
    }

    // Verified checkmark locking the open bottom-right corner.
    if (checkProgress > 0.0) {
      final checkPath = Path()
        ..moveTo(p(60, 74).dx, p(60, 74).dy)
        ..lineTo(p(71, 85).dx, p(71, 85).dy)
        ..lineTo(p(93, 61).dx, p(93, 61).dy);
      final checkPaint = Paint()
        ..color = checkColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = emblemDim * 0.088
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final pivot = p(74, 74);
      final pop = checkProgress < 1.0
          ? 0.90 + 0.16 * math.sin(checkProgress * math.pi * 0.85)
          : 1.0;

      canvas.save();
      canvas.translate(pivot.dx, pivot.dy);
      canvas.scale(pop);
      canvas.translate(-pivot.dx, -pivot.dy);
      _drawPartialPath(canvas, checkPath, checkPaint, checkProgress);
      canvas.restore();
    }
  }

  void _paintBrackets(Canvas canvas, Size size, double dim) {
    final eased = Curves.easeOutBack
        .transform(bracketProgress)
        .clamp(0.0, 1.08);
    final alpha = (bracketProgress * 1.4).clamp(0.0, 1.0);
    final expand = (1.0 - eased) * dim * 0.11;
    final inset = dim * 0.105 - expand;
    final left = (size.width - dim) * 0.5 + inset;
    final top = (size.height - dim) * 0.5 + inset;
    final right = left + dim - inset * 2;
    final bottom = top + dim - inset * 2;

    final arm = dim * 0.135;
    final shortArm = dim * 0.085;
    final r = dim * 0.052;

    final paint = Paint()
      ..color = bracketColor.withValues(alpha: 0.62 * alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = dim * 0.028
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final corners = [
      (left, top, 1.0, 1.0, arm, 1.0),
      (right, top, -1.0, 1.0, arm, 1.0),
      (left, bottom, 1.0, -1.0, arm, 1.0),
      (right, bottom, -1.0, -1.0, shortArm, 0.7),
    ];

    for (final (x, y, dx, dy, len, weight) in corners) {
      paint.color = bracketColor.withValues(alpha: 0.62 * alpha * weight);
      final path = Path()
        ..moveTo(x, y + dy * len)
        ..lineTo(x, y + dy * r)
        ..quadraticBezierTo(x, y, x + dx * r, y)
        ..lineTo(x + dx * len, y);
      canvas.drawPath(path, paint);
    }
  }

  void _paintScanBeam(Canvas canvas, Size size, double dim) {
    final envelope = math.sin(scanProgress * math.pi).clamp(0.0, 1.0);
    final padX = dim * 0.14;
    final left = (size.width - dim) * 0.5 + padX;
    final right = (size.width + dim) * 0.5 - padX;
    final topBound = (size.height - dim) * 0.5 + dim * 0.14;
    final bottomBound = (size.height + dim) * 0.5 - dim * 0.14;
    final beamY = ui.lerpDouble(topBound, bottomBound, scanProgress)!;

    final trailHeight = dim * 0.22;
    final trailTop = math.max(topBound, beamY - trailHeight);
    final trailRect = Rect.fromLTRB(left, trailTop, right, beamY);
    final trailPaint = Paint()
      ..shader = ui.Gradient.radial(
        Offset(size.width * 0.5, beamY),
        (right - left) * 0.54,
        [
          bracketColor.withValues(alpha: 0.34 * envelope),
          bracketColor.withValues(alpha: 0.12 * envelope),
          bracketColor.withValues(alpha: 0.0),
        ],
        const [0.0, 0.55, 1.0],
      );
    canvas.save();
    canvas.clipRect(trailRect);
    canvas.drawRect(trailRect, trailPaint);
    canvas.restore();

    final beamPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(left, beamY),
        Offset(right, beamY),
        [
          bracketColor.withValues(alpha: 0.0),
          bracketColor.withValues(alpha: 0.92 * envelope),
          Colors.white.withValues(alpha: 0.96 * envelope),
          bracketColor.withValues(alpha: 0.92 * envelope),
          bracketColor.withValues(alpha: 0.0),
        ],
        const [0.0, 0.18, 0.5, 0.82, 1.0],
      )
      ..strokeWidth = math.max(2.0, dim * 0.017)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(left, beamY), Offset(right, beamY), beamPaint);
  }

  void _drawPartialPath(
    Canvas canvas,
    Path path,
    Paint paint,
    double progress,
  ) {
    if (progress <= 0.0) return;
    if (progress >= 1.0) {
      canvas.drawPath(path, paint);
      return;
    }
    for (final metric in path.computeMetrics()) {
      canvas.drawPath(metric.extractPath(0, metric.length * progress), paint);
    }
  }

  @override
  bool shouldRepaint(_PackLogoMarkPainter old) =>
      old.color != color ||
      old.clocheColor != clocheColor ||
      old.checkColor != checkColor ||
      old.bracketColor != bracketColor ||
      old.showBrackets != showBrackets ||
      old.showFills != showFills ||
      old.bagProgress != bagProgress ||
      old.clocheProgress != clocheProgress ||
      old.fillOpacity != fillOpacity ||
      old.bracketProgress != bracketProgress ||
      old.scanProgress != scanProgress ||
      old.checkProgress != checkProgress ||
      old.pulseProgress != pulseProgress;
}
