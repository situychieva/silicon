import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/brand_logo.dart';
import '../../app/router.dart';
import '../../app/theme.dart';

/// Animated launch screen that bridges the native navy launch backdrop into
/// [HomeScreen] with a choreographed viewfinder lock, HoReCa takeout bag and
/// serving cloche draw-on, AI scan sweep, verified checkmark pulse, and
/// wordmark reveal.
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    this.onComplete,
    this.duration = const Duration(milliseconds: 2200),
    @visibleForTesting this.progressOverride,
  });

  /// Called once when the splash finishes (or is tapped to skip).
  /// Defaults to `context.go(Routes.home)`.
  final VoidCallback? onComplete;

  /// Full timeline length when motion is enabled.
  final Duration duration;

  /// When non-null, freezes the visual timeline at this normalized progress
  /// (`0.0` to `1.0`) without starting the animation or navigating away.
  final double? progressOverride;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _started = false;
  bool _finished = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _finish();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;

    final override = widget.progressOverride;
    if (override != null) {
      _controller.value = override.clamp(0.0, 1.0);
      return;
    }

    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      _controller.duration = const Duration(milliseconds: 350);
    }
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _finish() {
    if (_finished || !mounted) return;
    _finished = true;
    final callback = widget.onComplete;
    if (callback != null) {
      callback();
    } else {
      context.go(Routes.home);
    }
  }

  double _interval(double t, double begin, double end, [Curve? curve]) {
    if (t <= begin) return 0.0;
    if (t >= end) return 1.0;
    final raw = (t - begin) / (end - begin);
    return curve != null ? curve.transform(raw) : raw;
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        key: const Key('splash-screen'),
        backgroundColor: PackColors.navy,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.progressOverride == null ? _finish : null,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final t = _controller.value;

              // Reduced motion shows the completed emblem fading in gently.
              final bracketProgress = _reduceMotion
                  ? 1.0
                  : _interval(t, 0.00, 0.28, Curves.easeOutCubic);
              final bagProgress = _reduceMotion
                  ? 1.0
                  : _interval(t, 0.05, 0.34, Curves.easeInOutCubic);
              final clocheProgress = _reduceMotion
                  ? 1.0
                  : _interval(t, 0.18, 0.42, Curves.easeOutCubic);
              final fillOpacity = _reduceMotion
                  ? 1.0
                  : _interval(t, 0.24, 0.44, Curves.easeOut);
              final scanProgress = _reduceMotion
                  ? 0.0
                  : _interval(t, 0.34, 0.58, Curves.easeInOutSine);
              final checkProgress = _reduceMotion
                  ? 1.0
                  : _interval(t, 0.54, 0.72, Curves.easeOutCubic);
              final pulseProgress = _reduceMotion
                  ? 0.0
                  : _interval(t, 0.56, 0.84);
              final haloOpacity = _reduceMotion
                  ? 1.0
                  : _interval(t, 0.54, 0.74, Curves.easeOut);
              final wordmarkProgress = _reduceMotion
                  ? 1.0
                  : _interval(t, 0.58, 0.78, Curves.easeOutCubic);
              final taglineProgress = _reduceMotion
                  ? 1.0
                  : _interval(t, 0.66, 0.84, Curves.easeOutCubic);
              final reducedFade = _reduceMotion
                  ? Curves.easeOut.transform(t)
                  : 1.0;

              // Ambient background glow intensifies as scan locks and verifies.
              final glowStrength = _reduceMotion
                  ? 0.22 * reducedFade
                  : 0.07 +
                        0.19 * _interval(t, 0.15, 0.65, Curves.easeOut) -
                        0.03 * _interval(t, 0.72, 0.96, Curves.easeInOut);

              // Three status pills light up across construct -> scan -> verify.
              final litSegments = _reduceMotion
                  ? 3
                  : (t >= 0.60
                        ? 3
                        : t >= 0.36
                        ? 2
                        : t >= 0.12
                        ? 1
                        : 0);

              return Opacity(
                opacity: reducedFade,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Subtle precision dot-grid backdrop and emerald ambient light.
                    CustomPaint(
                      painter: _SplashBackdropPainter(
                        glowStrength: glowStrength,
                      ),
                    ),
                    SafeArea(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final short = constraints.maxHeight < 620;
                          final emblemSize = short ? 132.0 : 156.0;
                          final wordmarkSize = short ? 34.0 : 40.0;

                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 32,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Hero emblem with subtle illuminated emerald halo.
                                  SizedBox(
                                    width: emblemSize * 1.28,
                                    height: emblemSize * 1.28,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        // Soft rounded emerald card emerging on verification.
                                        Opacity(
                                          opacity: haloOpacity,
                                          child: Container(
                                            width: emblemSize * 1.08,
                                            height: emblemSize * 1.08,
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    emblemSize * 0.26,
                                                  ),
                                              gradient: LinearGradient(
                                                begin: Alignment.topLeft,
                                                end: Alignment.bottomRight,
                                                colors: [
                                                  const Color(0xFF0E9873)
                                                      .withValues(alpha: 0.28),
                                                  PackColors.brand.withValues(
                                                    alpha: 0.16,
                                                  ),
                                                  const Color(0xFF064A3B)
                                                      .withValues(alpha: 0.22),
                                                ],
                                              ),
                                              border: Border.all(
                                                color: PackColors.scanFrame
                                                    .withValues(alpha: 0.24),
                                                width: 1.2,
                                              ),
                                            ),
                                          ),
                                        ),
                                        PackLogoMark(
                                          key: const Key('splash-logo-mark'),
                                          size: emblemSize,
                                          color: Colors.white,
                                          clocheColor:
                                              PackLogoMark.defaultClocheOnDark,
                                          checkColor: PackColors.scanFrame,
                                          bracketColor: PackColors.scanFrame,
                                          showBrackets: true,
                                          bagProgress: bagProgress,
                                          clocheProgress: clocheProgress,
                                          fillOpacity: fillOpacity,
                                          bracketProgress: bracketProgress,
                                          scanProgress: scanProgress,
                                          checkProgress: checkProgress,
                                          pulseProgress: pulseProgress,
                                          semanticLabel: 'PackCheck logo',
                                        ),
                                      ],
                                    ),
                                  ),
                                  SizedBox(height: short ? 16 : 24),
                                  // Wordmark reveal.
                                  Opacity(
                                    opacity: wordmarkProgress,
                                    child: Transform.translate(
                                      offset: Offset(
                                        0,
                                        14 * (1.0 - wordmarkProgress),
                                      ),
                                      child: Text.rich(
                                        key: const Key('splash-wordmark'),
                                        TextSpan(
                                          style: TextStyle(
                                            fontSize: wordmarkSize,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: -1.1,
                                            height: 1.05,
                                            color: Colors.white,
                                          ),
                                          children: const [
                                            TextSpan(text: 'Pack'),
                                            TextSpan(
                                              text: 'Check',
                                              style: TextStyle(
                                                color: PackColors.logoOnDark,
                                              ),
                                            ),
                                          ],
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  // Tagline reveal.
                                  Opacity(
                                    opacity: taglineProgress,
                                    child: Transform.translate(
                                      offset: Offset(
                                        0,
                                        10 * (1.0 - taglineProgress),
                                      ),
                                      child: const Text(
                                        'AI PACKING FOR HORECA',
                                        key: Key('splash-tagline'),
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: 3.0,
                                          color: PackColors.onNavyMuted,
                                        ),
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: short ? 28 : 40),
                                  // Three-segment progress bar echoing PackCheck's checklist header.
                                  Opacity(
                                    opacity: _reduceMotion
                                        ? 1.0
                                        : _interval(t, 0.08, 0.24),
                                    child: _SplashProgressPills(
                                      litCount: litSegments,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SplashProgressPills extends StatelessWidget {
  const _SplashProgressPills({required this.litCount});

  final int litCount;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: i < litCount ? 28 : 16,
            height: 4.5,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              color: i < litCount
                  ? PackColors.scanFrame
                  : Colors.white.withValues(alpha: 0.16),
            ),
          ),
        ],
      ],
    );
  }
}

/// Paints the ambient emerald glow and ultra-subtle optical dot matrix behind
/// the animated emblem.
class _SplashBackdropPainter extends CustomPainter {
  const _SplashBackdropPainter({required this.glowStrength});

  final double glowStrength;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.44);
    final maxDim = math.max(size.width, size.height);

    // Subtle deep gradient vignette for richness over PackColors.navy.
    final bgShader = RadialGradient(
      center: const Alignment(0, -0.12),
      radius: 0.95,
      colors: [
        PackColors.brand.withValues(alpha: glowStrength),
        PackColors.navy.withValues(alpha: 0.0),
        const Color(0xFF0E1420).withValues(alpha: 0.55),
      ],
      stops: const [0.0, 0.52, 1.0],
    ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..shader = bgShader);

    // Subtle precision dot matrix softly radiating near the emblem center.
    const spacing = 26.0;
    final fadeRadius = math.min(size.width, size.height) * 0.48;
    final dotPaint = Paint()..style = PaintingStyle.fill;
    final startX = (center.dx - fadeRadius).floorToDouble();
    final endX = (center.dx + fadeRadius).ceilToDouble();
    final startY = (center.dy - fadeRadius).floorToDouble();
    final endY = (center.dy + fadeRadius).ceilToDouble();

    final firstX = (startX / spacing).ceil() * spacing;
    final firstY = (startY / spacing).ceil() * spacing;

    for (var x = firstX; x <= endX; x += spacing) {
      for (var y = firstY; y <= endY; y += spacing) {
        final dist = (Offset(x, y) - center).distance;
        if (dist > fadeRadius) continue;
        final falloff = (1.0 - dist / fadeRadius);
        final alpha = falloff * falloff * 0.08 * (0.4 + glowStrength * 2.5);
        dotPaint.color = PackColors.logoOnDark.withValues(
          alpha: alpha.clamp(0.0, 0.12),
        );
        canvas.drawCircle(Offset(x, y), 1.25, dotPaint);
      }
    }

    // Soft mint pinpoint highlight behind the emblem core.
    final coreGlow = RadialGradient(
      colors: [
        PackColors.scanFrame.withValues(alpha: glowStrength * 0.35),
        PackColors.scanFrame.withValues(alpha: 0.0),
      ],
    ).createShader(Rect.fromCircle(center: center, radius: maxDim * 0.24));
    canvas.drawCircle(center, maxDim * 0.24, Paint()..shader = coreGlow);
  }

  @override
  bool shouldRepaint(_SplashBackdropPainter oldDelegate) =>
      oldDelegate.glowStrength != glowStrength;
}
