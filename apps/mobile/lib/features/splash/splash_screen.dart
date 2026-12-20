import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/brand_logo.dart';
import '../../app/router.dart';
import '../../app/theme.dart';

/// Launch screen in the website's style (packcheck-blush.vercel.app), told
/// as the site's pitch: the problem, AI detection, then PackCheck verified.
///
/// Opens pixel-matched to the native launch screen — the 56pt ink mark centred
/// on paper yellow — then smoothly glides the mark up into the hero stage where
/// it bursts open into the startled fries carton. A minimalist viewfinder scans
/// the missing fries before they crouch and leap along a curved arc right into
/// the takeout-bag mascot's hand as the status card performs a 3D flip to
/// "Order checked". The tilted wordmark and tagline emerge before [HomeScreen].
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    this.onComplete,
    this.duration = const Duration(milliseconds: 3400),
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

  /// Size of the mark on the native launch screens (`LaunchImage`,
  /// `launch_mark.xml`), so the first Flutter frame matches them.
  static const nativeMarkSize = 56.0;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _started = false;
  bool _finished = false;
  bool _reduceMotion = false;

  static const _friesAsset = AssetImage('assets/images/fries.png');
  static const _mascotAsset = AssetImage('assets/images/mascot.png');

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

    // Decode raster hero art immediately during the launch-mark handoff so
    // character entrances stay locked to 60/120fps with zero first-frame hitch.
    precacheImage(_friesAsset, context);
    precacheImage(_mascotAsset, context);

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
    if (_finished || !mounted || widget.progressOverride != null) return;
    _finished = true;
    final callback = widget.onComplete;
    if (callback != null) {
      callback();
    } else {
      context.go(Routes.home);
    }
  }

  /// Normalized progress through `[begin, end]`; immediately `1.0` when reduced
  /// motion is active so the screen rests on its final composed frame.
  double _phase(double t, double begin, double end, [Curve? curve]) {
    if (_reduceMotion || t >= end) return 1.0;
    if (t <= begin) return 0.0;
    final raw = (t - begin) / (end - begin);
    return curve != null ? curve.transform(raw) : raw;
  }

  /// Under-damped spring normalized so `f(0) == 0` and `f(1) == 1`.
  /// Using `cycles = k + 0.25` makes `cos(2π * cycles) == 0` at `p = 1.0`.
  static double _spring(
    double p, {
    double damping = 4.8,
    double cycles = 1.25,
  }) {
    if (p <= 0) return 0.0;
    if (p >= 1) return 1.0;
    return 1.0 - math.exp(-damping * p) * math.cos(cycles * 2 * math.pi * p);
  }

  @override
  Widget build(BuildContext context) {
    final safePadding = MediaQuery.paddingOf(context);
    final safeCenterOffset = (safePadding.top - safePadding.bottom) / 2;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        key: const Key('splash-screen'),
        backgroundColor: PackColors.paper,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.progressOverride == null ? _finish : null,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final t = _controller.value;

              // --- Act 0: Seamless native launch-mark handoff (0.00 -> 0.12)
              final markWindup = _phase(t, 0.0, 0.035, Curves.easeInOutCubic);
              final markGlide = _phase(t, 0.025, 0.115, Curves.easeInOutCubic);
              final markBurst = _phase(t, 0.08, 0.118, Curves.easeInQuart);
              final burstRipple = _phase(t, 0.085, 0.25, Curves.easeOutCubic);

              // --- Act 1: Startled fries & AI viewfinder check (0.105 -> 0.51)
              final friesIn = _phase(t, 0.105, 0.23);
              final friesCrouch = _phase(t, 0.40, 0.44, Curves.easeInOutQuad);
              final friesLeap = _phase(t, 0.44, 0.51, Curves.easeInCubic);
              final panicEnv =
                  _phase(t, 0.19, 0.25, Curves.easeOut) *
                  (1.0 - _phase(t, 0.38, 0.42, Curves.easeIn));
              final panicPhase = _phase(t, 0.19, 0.42);

              final scanFrameIn = _phase(t, 0.14, 0.24, Curves.easeOutCubic);
              final scanSweep = _phase(t, 0.23, 0.40, Curves.easeInOutSine);
              final scanConfirm = _phase(t, 0.50, 0.59, Curves.easeOutCubic);
              final scanFrameOut = _phase(t, 0.59, 0.68, Curves.easeInCubic);

              final cardIn = _phase(t, 0.14, 0.27);
              final alertPulse = _phase(t, 0.22, 0.48);

              // --- Act 2: Mascot catches fries & 3D card flip (0.47 -> 0.78)
              final mascotIn = _phase(t, 0.47, 0.64);
              final mascotStrutBlend = _reduceMotion
                  ? 0.0
                  : _phase(t, 0.60, 0.72, Curves.easeOutCubic);
              final strutCycle = _reduceMotion ? 0.0 : _phase(t, 0.60, 1.0);
              final celebrateBurst = _phase(t, 0.51, 0.73, Curves.easeOutCubic);
              final auraBloom = _phase(t, 0.48, 0.72, Curves.easeOutQuart);
              final ambientTwinkle = _reduceMotion ? 1.0 : _phase(t, 0.55, 1.0);

              final cardFlip = _phase(t, 0.50, 0.65, Curves.easeInOutCubic);
              final checkDraw = _phase(t, 0.57, 0.71, Curves.easeOutCubic);
              final checkPop = _phase(t, 0.60, 0.74, Curves.easeOutCubic);
              final cardSheen = _phase(t, 0.64, 0.78, Curves.easeInOutSine);

              // --- Act 3: Editorial wordmark, tagline & fluid pills (0.60 -> 0.90)
              final wordmarkIn = _phase(t, 0.60, 0.78, Curves.easeOutQuart);
              final wordmarkTilt = _spring(
                _phase(t, 0.60, 0.82),
                damping: 5.2,
                cycles: 1.25,
              );
              final wordmarkMark = _phase(t, 0.65, 0.87);
              final taglineIn = _phase(t, 0.70, 0.86, Curves.easeOutQuart);
              final pillsIn = _phase(t, 0.08, 0.18, Curves.easeOutCubic);

              // Continuous per-pill progress across the three narrative beats.
              final pillProgress = [
                _phase(t, 0.09, 0.48, Curves.easeInOutSine),
                _phase(t, 0.48, 0.72, Curves.easeInOutSine),
                _phase(t, 0.72, 0.90, Curves.easeInOutSine),
              ];

              return Opacity(
                opacity: _reduceMotion ? Curves.easeOut.transform(t) : 1.0,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final short = constraints.maxHeight < 620;
                    final stageSize = short ? 182.0 : 238.0;
                    // Vertical offset from SafeArea centre to _Stage centre,
                    // derived from the elements stacked below _Stage.
                    final belowStage = short ? 118.0 : 152.0;
                    final stageOffsetFromScreenCenter =
                        safeCenterOffset - (belowStage / 2);

                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        // Subtle studio aura & ambient geometric sparkles.
                        CustomPaint(
                          painter: _BackdropAuraPainter(
                            stageCenterY:
                                (constraints.maxHeight / 2) +
                                stageOffsetFromScreenCenter,
                            stageSize: stageSize,
                            auraBloom: auraBloom,
                            burstRipple: burstRipple,
                            celebrateBurst: celebrateBurst,
                            ambientTwinkle: ambientTwinkle,
                            reduceMotion: _reduceMotion,
                          ),
                        ),
                        SafeArea(
                          child: Center(
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: short ? 20 : 28,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _Stage(
                                    size: stageSize,
                                    short: short,
                                    friesIn: friesIn,
                                    friesCrouch: friesCrouch,
                                    friesLeap: friesLeap,
                                    panicEnv: panicEnv,
                                    panicPhase: panicPhase,
                                    scanFrameIn: scanFrameIn,
                                    scanSweep: scanSweep,
                                    scanConfirm: scanConfirm,
                                    scanFrameOut: scanFrameOut,
                                    mascotIn: mascotIn,
                                    mascotStrutBlend: mascotStrutBlend,
                                    strutCycle: strutCycle,
                                    cardIn: cardIn,
                                    alertPulse: alertPulse,
                                    cardFlip: cardFlip,
                                    checkDraw: checkDraw,
                                    checkPop: checkPop,
                                    cardSheen: cardSheen,
                                  ),
                                  SizedBox(height: short ? 18 : 26),
                                  Transform.rotate(
                                    // Align clip baseline to PackLogo's -3° tilt so letters
                                    // emerge cleanly along their own slanted baseline.
                                    angle: -3 * math.pi / 180,
                                    child: ClipRect(
                                      clipper: const _BaselineRevealClipper(),
                                      child: Transform.rotate(
                                        angle: 3 * math.pi / 180,
                                        child: Opacity(
                                          opacity: (wordmarkIn * 1.45).clamp(
                                            0.0,
                                            1.0,
                                          ),
                                          child: Transform.translate(
                                            offset: Offset(
                                              0,
                                              26 * (1 - wordmarkIn),
                                            ),
                                            child: Transform.rotate(
                                              // Swings smoothly into the brand -3° angle.
                                              angle:
                                                  -0.075 * (1 - wordmarkTilt),
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: PackLogo(
                                                  key: const Key(
                                                    'splash-wordmark',
                                                  ),
                                                  scale: short ? 1.2 : 1.45,
                                                  markTurns:
                                                      -0.38 *
                                                      (1 -
                                                          Curves.easeOutCubic
                                                              .transform(
                                                                wordmarkMark,
                                                              )),
                                                  markProgress: wordmarkMark,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: short ? 10 : 14),
                                  ClipRect(
                                    clipper: const _BaselineRevealClipper(),
                                    child: Opacity(
                                      opacity: taglineIn,
                                      child: Transform.translate(
                                        offset: Offset(
                                          0,
                                          14 * (1 - taglineIn),
                                        ),
                                        child: Text(
                                          'Catch mistakes during packing.',
                                          key: const Key('splash-tagline'),
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: short ? 15.5 : 17,
                                            fontWeight: FontWeight.w500,
                                            letterSpacing: lerpDouble(
                                              0.45,
                                              -0.2,
                                              taglineIn,
                                            ),
                                            color: PackColors.onPaperMuted,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: short ? 22 : 34),
                                  Opacity(
                                    opacity: pillsIn,
                                    child: _FluidProgressPills(
                                      progress: pillProgress,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // Pixel-matched to native LaunchImage / launch_mark at t=0,
                        // then glides upward with anticipation & bursts into the stage.
                        if (markBurst < 1.0)
                          Center(
                            child: Transform.translate(
                              offset: Offset(
                                0,
                                stageOffsetFromScreenCenter * markGlide,
                              ),
                              child: Transform.rotate(
                                angle:
                                    (-0.24 * markWindup) +
                                    (markGlide * math.pi * 1.25),
                                child: Transform.scale(
                                  scale:
                                      ((1.0 +
                                                  0.16 * markWindup +
                                                  0.22 *
                                                      math.sin(
                                                        markGlide * math.pi,
                                                      )) *
                                              (1.0 - markBurst))
                                          .clamp(0.0, 2.0),
                                  child: const PackLogoMark(
                                    key: Key('splash-launch-mark'),
                                    size: SplashScreen.nativeMarkSize,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Clips only below the bottom baseline while keeping wide headroom on top and
/// sides so tilted typography never gets clipped during its spring reveal.
class _BaselineRevealClipper extends CustomClipper<Rect> {
  const _BaselineRevealClipper();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-64, -48, size.width + 64, size.height + 8);

  @override
  bool shouldReclip(covariant CustomClipper<Rect> oldClipper) => false;
}

/// Subtle warm cream radial glow + expanding concentric ripples + ambient stars.
class _BackdropAuraPainter extends CustomPainter {
  const _BackdropAuraPainter({
    required this.stageCenterY,
    required this.stageSize,
    required this.auraBloom,
    required this.burstRipple,
    required this.celebrateBurst,
    required this.ambientTwinkle,
    required this.reduceMotion,
  });

  final double stageCenterY;
  final double stageSize;
  final double auraBloom;
  final double burstRipple;
  final double celebrateBurst;
  final double ambientTwinkle;
  final bool reduceMotion;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, stageCenterY);

    // 1. Soft cream radial halo behind the hero character.
    final haloStrength =
        (0.24 * (1 - (burstRipple - 1).abs().clamp(0.0, 1.0)) + 0.58 * auraBloom)
            .clamp(0.0, 0.58);
    if (haloStrength > 0.005) {
      final radius = stageSize * (0.62 + 0.26 * auraBloom);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            PackColors.cream.withValues(alpha: haloStrength),
            PackColors.cream.withValues(alpha: haloStrength * 0.35),
            PackColors.cream.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    // 2. Act-0 launch-mark burst ripple & radial comic sparks.
    if (!reduceMotion && burstRipple > 0 && burstRipple < 1) {
      final fade = (1.0 - burstRipple).clamp(0.0, 1.0);
      final ringRadius = lerpDouble(20, stageSize * 0.62, burstRipple)!;
      canvas.drawCircle(
        center,
        ringRadius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = lerpDouble(3.2, 0.8, burstRipple)!
          ..color = PackColors.logoInk.withValues(alpha: 0.24 * fade * fade),
      );
      _drawSparkBurst(
        canvas,
        center: center,
        progress: burstRipple,
        count: 8,
        innerBase: 18,
        travel: stageSize * 0.42,
        dashLen: 14,
        angleOffset: math.pi / 8,
      );
    }

    // 3. Act-2 catch celebration double ripple & rays.
    if (!reduceMotion && celebrateBurst > 0 && celebrateBurst < 1) {
      final fade = (1.0 - celebrateBurst).clamp(0.0, 1.0);
      final outerR = lerpDouble(
        stageSize * 0.26,
        stageSize * 0.78,
        celebrateBurst,
      )!;
      canvas.drawCircle(
        center,
        outerR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = lerpDouble(3.5, 0.8, celebrateBurst)!
          ..color = PackColors.logoInk.withValues(alpha: 0.22 * fade * fade),
      );
      final creamR = lerpDouble(
        stageSize * 0.16,
        stageSize * 0.64,
        celebrateBurst,
      )!;
      canvas.drawCircle(
        center,
        creamR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = lerpDouble(10.0, 1.5, celebrateBurst)!
          ..color = PackColors.cream.withValues(alpha: 0.65 * fade),
      );
      _drawSparkBurst(
        canvas,
        center: center,
        progress: celebrateBurst,
        count: 10,
        innerBase: stageSize * 0.34,
        travel: stageSize * 0.34,
        dashLen: 16,
        angleOffset: 0.18,
      );
    }

    // 4. Twinkling editorial 4-point sparkles gently framing the resting mascot.
    if (auraBloom > 0.15) {
      final appear = ((auraBloom - 0.15) / 0.85).clamp(0.0, 1.0);
      final stars = <(Offset, double, double)>[
        (Offset(-stageSize * 0.56, -stageSize * 0.30), 7.0, 0.0),
        (Offset(stageSize * 0.57, -stageSize * 0.14), 5.5, 1.7),
        (Offset(stageSize * 0.48, stageSize * 0.34), 6.2, 3.1),
      ];
      for (final (delta, baseRadius, phaseShift) in stars) {
        final pulse = reduceMotion
            ? 1.0
            : 0.78 +
                  0.22 * math.sin(ambientTwinkle * math.pi * 4 + phaseShift);
        final r = baseRadius * Curves.easeOutBack.transform(appear) * pulse;
        if (r <= 0.4) continue;
        _drawFourPointStar(
          canvas,
          center + delta,
          r,
          PackColors.logoInk.withValues(alpha: 0.82 * appear),
        );
      }
    }
  }

  static void _drawSparkBurst(
    Canvas canvas, {
    required Offset center,
    required double progress,
    required int count,
    required double innerBase,
    required double travel,
    required double dashLen,
    required double angleOffset,
  }) {
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    final length = dashLen * math.sin(progress * math.pi);
    if (length <= 0.5) return;
    final paint = Paint()
      ..color = PackColors.logoInk.withValues(alpha: 0.65 * fade)
      ..strokeWidth = lerpDouble(2.8, 1.4, progress)!
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < count; i++) {
      final angle = angleOffset + (i * 2 * math.pi / count);
      final r1 = innerBase + travel * progress;
      final r0 = math.max(0.0, r1 - length);
      final dir = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(center + dir * r0, center + dir * r1, paint);
    }
  }

  static void _drawFourPointStar(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
  ) {
    final inner = radius * 0.32;
    final path = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..quadraticBezierTo(
        center.dx + inner * 0.35,
        center.dy - inner * 0.35,
        center.dx + radius,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx + inner * 0.35,
        center.dy + inner * 0.35,
        center.dx,
        center.dy + radius,
      )
      ..quadraticBezierTo(
        center.dx - inner * 0.35,
        center.dy + inner * 0.35,
        center.dx - radius,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx - inner * 0.35,
        center.dy - inner * 0.35,
        center.dx,
        center.dy - radius,
      )
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_BackdropAuraPainter old) =>
      old.stageCenterY != stageCenterY ||
      old.stageSize != stageSize ||
      old.auraBloom != auraBloom ||
      old.burstRipple != burstRipple ||
      old.celebrateBurst != celebrateBurst ||
      old.ambientTwinkle != ambientTwinkle ||
      old.reduceMotion != reduceMotion;
}

/// The hero stage: grounded shadow, AI viewfinder sweep, startled fries leaping
/// into the takeout-bag mascot's hand, and the 3D-flipping status card.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.size,
    required this.short,
    required this.friesIn,
    required this.friesCrouch,
    required this.friesLeap,
    required this.panicEnv,
    required this.panicPhase,
    required this.scanFrameIn,
    required this.scanSweep,
    required this.scanConfirm,
    required this.scanFrameOut,
    required this.mascotIn,
    required this.mascotStrutBlend,
    required this.strutCycle,
    required this.cardIn,
    required this.alertPulse,
    required this.cardFlip,
    required this.checkDraw,
    required this.checkPop,
    required this.cardSheen,
  });

  final double size;
  final bool short;
  final double friesIn;
  final double friesCrouch;
  final double friesLeap;
  final double panicEnv;
  final double panicPhase;
  final double scanFrameIn;
  final double scanSweep;
  final double scanConfirm;
  final double scanFrameOut;
  final double mascotIn;
  final double mascotStrutBlend;
  final double strutCycle;
  final double cardIn;
  final double alertPulse;
  final double cardFlip;
  final double checkDraw;
  final double checkPop;
  final double cardSheen;

  @override
  Widget build(BuildContext context) {
    // --- Fries physics: spring entrance, cartoon double-hop, crouch, parabolic leap.
    final friesSpring = _SplashScreenState._spring(
      friesIn,
      damping: 4.8,
      cycles: 1.25,
    );
    // Two lively expressive hops while alarmed.
    final hopWave = math.sin(panicPhase * math.pi * 2).abs() * panicEnv;
    final panicLean = math.sin(panicPhase * math.pi * 4) * panicEnv;
    final leapArc = 4.0 * friesLeap * (1.0 - friesLeap);

    // Squash & stretch stays volume-preserving (sx * sy ≈ 1).
    final entryStretch =
        math.sin(friesIn * math.pi) * (1.0 - friesIn) * 0.24;
    final hopStretch = (hopWave - 0.35 * panicEnv) * 0.08;
    final crouchSquash = friesCrouch * (1.0 - friesLeap) * 0.16;
    final leapStretch = leapArc * 0.16;
    final friesScaleY =
        (1.0 + entryStretch + hopStretch - crouchSquash + leapStretch).clamp(
          0.72,
          1.32,
        );
    final friesScaleX = (1.0 / math.sqrt(friesScaleY)).clamp(0.78, 1.28);

    // Flies cleanly up-left right into the fries hand on mascot.png.
    final friesDx = -size * 0.30 * friesLeap;
    final friesDy =
        (34 * (1.0 - friesSpring)) -
        (11.0 * hopWave) +
        (8.0 * friesCrouch * (1.0 - friesLeap)) -
        (size * 0.21 * friesLeap) -
        (size * 0.17 * leapArc);
    final friesOpacity = ((friesIn * 4.2).clamp(0.0, 1.0) *
            (1.0 - Curves.easeInCubic.transform(friesLeap)))
        .clamp(0.0, 1.0);

    // --- Mascot physics: buoyant stride-in from right, catch squash, living strut cycle.
    final mascotSpring = _SplashScreenState._spring(
      mascotIn,
      damping: 5.0,
      cycles: 1.25,
    );
    // Completes 2 full sinusoidal cycles across 0.60 -> 1.00, ending upright at 0.
    final strutSin = math.sin(strutCycle * math.pi * 4) * mascotStrutBlend;
    final strutBounce = strutSin.abs();

    final catchSquash =
        math.sin(mascotIn * math.pi) * (mascotIn > 0.35 ? 0.08 : -0.10);
    final strutStretch = (strutBounce - 0.45 * mascotStrutBlend) * 0.032;
    final mascotScaleY = (1.0 - catchSquash + strutStretch).clamp(0.84, 1.18);
    final mascotScaleX = (1.0 / math.sqrt(mascotScaleY)).clamp(0.86, 1.16);
    final mascotScale = (0.62 + 0.38 * mascotSpring).clamp(0.0, 1.25);

    final mascotDx =
        size * 0.22 * (1.0 - Curves.easeOutQuart.transform(mascotIn));
    final mascotDy = (22 * (1.0 - mascotSpring)) - (6.0 * strutBounce);
    final mascotOpacity = (mascotIn * 3.8).clamp(0.0, 1.0);

    // --- Ground shadow reacts physically to whichever hero is currently on stage.
    final double shadowPresence;
    final double elevationNorm;
    if (mascotIn > 0.15) {
      shadowPresence = mascotOpacity;
      elevationNorm =
          ((1.0 - mascotSpring).clamp(0.0, 1.0) * 0.7 + strutBounce * 0.3)
              .clamp(0.0, 1.0);
    } else if (friesIn > 0) {
      shadowPresence = friesOpacity;
      elevationNorm =
          ((1.0 - friesSpring).clamp(0.0, 1.0) * 0.5 +
                  hopWave * 0.35 +
                  leapArc * 0.7)
              .clamp(0.0, 1.0);
    } else {
      shadowPresence = 0.0;
      elevationNorm = 0.0;
    }

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Reactive contact shadow anchoring characters onto the yellow paper.
          if (shadowPresence > 0.01)
            Positioned(
              left: size * 0.18,
              right: size * 0.18,
              bottom: size * 0.03,
              height: size * 0.095,
              child: Opacity(
                opacity: (shadowPresence * (0.16 - 0.07 * elevationNorm)).clamp(
                  0.0,
                  1.0,
                ),
                child: Transform.scale(
                  scaleX: 1.0 - 0.24 * elevationNorm,
                  scaleY: 1.0 - 0.18 * elevationNorm,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.all(
                        Radius.elliptical(size, size * 0.24),
                      ),
                      gradient: RadialGradient(
                        colors: [
                          PackColors.logoInk,
                          PackColors.logoInk.withValues(alpha: 0.45),
                          PackColors.logoInk.withValues(alpha: 0.0),
                        ],
                        stops: const [0.0, 0.58, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // AI Vision minimalist viewfinder brackets + PackCheck scan sweep.
          if (scanFrameIn > 0 && scanFrameOut < 1)
            Positioned.fill(
              child: CustomPaint(
                painter: _ViewfinderPainter(
                  frameIn: scanFrameIn,
                  sweep: scanSweep,
                  confirm: scanConfirm,
                  frameOut: scanFrameOut,
                ),
              ),
            ),

          // Act 1: Startled fries carton with squash-and-stretch + parabolic leap.
          if (friesIn > 0 && friesLeap < 1)
            Positioned.fill(
              child: Opacity(
                opacity: friesOpacity,
                child: Transform.translate(
                  offset: Offset(friesDx, friesDy),
                  child: Transform.rotate(
                    angle: (0.095 * panicLean) - (0.42 * friesLeap),
                    alignment: Alignment.bottomCenter,
                    child: Transform(
                      alignment: Alignment.bottomCenter,
                      transform: Matrix4.diagonal3Values(
                        (0.58 + 0.42 * friesSpring) *
                            (1.0 - 0.56 * friesLeap) *
                            friesScaleX,
                        (0.58 + 0.42 * friesSpring) *
                            (1.0 - 0.56 * friesLeap) *
                            friesScaleY,
                        1.0,
                      ),
                      child: _Art(
                        'assets/images/fries.png',
                        key: const Key('splash-fries'),
                        size: size * 0.88,
                        label:
                            'A startled carton of fries waving for attention',
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Act 2: Hero takeout-bag mascot striding in and catching the fries.
          if (mascotIn > 0)
            Positioned.fill(
              child: Opacity(
                opacity: mascotOpacity,
                child: Transform.translate(
                  offset: Offset(mascotDx, mascotDy),
                  child: Transform.rotate(
                    angle: 0.042 * strutSin,
                    alignment: Alignment.bottomCenter,
                    child: Transform(
                      alignment: Alignment.bottomCenter,
                      transform: Matrix4.diagonal3Values(
                        mascotScale * mascotScaleX,
                        mascotScale * mascotScaleY,
                        1.0,
                      ),
                      child: _Art(
                        'assets/images/mascot.png',
                        key: const Key('splash-mascot'),
                        size: size,
                        label:
                            'A smiling takeout bag carrying fries and a '
                            'checked receipt',
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Brutalist cream status card with true 3D perspective flip.
          if (cardIn > 0)
            Positioned(
              left: short ? -size * 0.07 : -size * 0.11,
              bottom: -size * 0.01,
              child: _StatusCard3D(
                minWidth: short ? 212 : 234,
                cardIn: cardIn,
                alertPulse: alertPulse,
                flip: cardFlip,
                checkDraw: checkDraw,
                checkPop: checkPop,
                sheen: cardSheen,
              ),
            ),
        ],
      ),
    );
  }
}

/// Minimalist rounded L-corner viewfinder + clean cream/ink scan sweep that
/// tells PackCheck's AI inspection story without breaking the editorial palette.
class _ViewfinderPainter extends CustomPainter {
  const _ViewfinderPainter({
    required this.frameIn,
    required this.sweep,
    required this.confirm,
    required this.frameOut,
  });

  final double frameIn;
  final double sweep;
  final double confirm;
  final double frameOut;

  @override
  void paint(Canvas canvas, Size size) {
    final opacity = (frameIn * (1.0 - frameOut)).clamp(0.0, 1.0);
    if (opacity <= 0.01) return;

    // Brackets frame the character area cleanly above the bottom status card.
    final squeeze = math.sin(confirm * math.pi) * 6.0;
    final insetX =
        lerpDouble(-14.0, 4.0, frameIn)! + squeeze - (10.0 * frameOut);
    final topY = lerpDouble(-10.0, 2.0, frameIn)! + squeeze - (8.0 * frameOut);
    final bottomY =
        size.height * 0.78 -
        lerpDouble(-10.0, 2.0, frameIn)! -
        squeeze +
        (8.0 * frameOut);
    final rect = Rect.fromLTRB(
      insetX,
      topY,
      size.width - insetX,
      bottomY,
    );
    final arm = size.width * 0.12;
    final r = 10.0;

    final bracketPaint = Paint()
      ..color = PackColors.logoInk.withValues(alpha: 0.48 * opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    void drawCorner(Offset corner, double sx, double sy) {
      final path = Path()
        ..moveTo(corner.dx + sx * arm, corner.dy)
        ..lineTo(corner.dx + sx * r, corner.dy)
        ..quadraticBezierTo(corner.dx, corner.dy, corner.dx, corner.dy + sy * r)
        ..lineTo(corner.dx, corner.dy + sy * arm);
      canvas.drawPath(path, bracketPaint);
    }

    drawCorner(rect.topLeft, 1, 1);
    drawCorner(rect.topRight, -1, 1);
    drawCorner(rect.bottomLeft, 1, -1);
    drawCorner(rect.bottomRight, -1, -1);

    // Editorial scan sweep glides across the fries during inspection.
    if (sweep > 0 && sweep < 1) {
      final sweepFade = math.sin(sweep * math.pi).clamp(0.0, 1.0);
      final scanY = lerpDouble(rect.top + 10, rect.bottom - 10, sweep)!;
      final scanLeft = rect.left + 8;
      final scanRight = rect.right - 8;
      const trailHeight = 36.0;

      final trailRect = Rect.fromLTRB(
        scanLeft,
        (scanY - trailHeight).clamp(rect.top, scanY),
        scanRight,
        scanY,
      );
      canvas.drawRect(
        trailRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              PackColors.cream.withValues(alpha: 0.0),
              PackColors.cream.withValues(alpha: 0.72 * sweepFade),
            ],
          ).createShader(trailRect),
      );

      canvas.drawLine(
        Offset(scanLeft, scanY),
        Offset(scanRight, scanY),
        Paint()
          ..shader = LinearGradient(
            colors: [
              PackColors.logoInk.withValues(alpha: 0.0),
              PackColors.logoInk.withValues(alpha: 0.85 * sweepFade),
              PackColors.logoInk.withValues(alpha: 0.85 * sweepFade),
              PackColors.logoInk.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.12, 0.88, 1.0],
          ).createShader(Rect.fromLTRB(scanLeft, scanY, scanRight, scanY + 2))
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_ViewfinderPainter old) =>
      old.frameIn != frameIn ||
      old.sweep != sweep ||
      old.confirm != confirm ||
      old.frameOut != frameOut;
}

class _Art extends StatelessWidget {
  const _Art(this.asset, {super.key, required this.size, required this.label});

  final String asset;
  final double size;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Image.asset(
        asset,
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
        semanticLabel: label,
      ),
    );
  }
}

/// Cream card with an ink border, reactive hard offset shadow, true 3D X-axis
/// perspective flip, pulsing warning seal, drawing checkmark, and landing sheen.
class _StatusCard3D extends StatelessWidget {
  const _StatusCard3D({
    required this.minWidth,
    required this.cardIn,
    required this.alertPulse,
    required this.flip,
    required this.checkDraw,
    required this.checkPop,
    required this.sheen,
  });

  final double minWidth;
  final double cardIn;
  final double alertPulse;
  final double flip;
  final double checkDraw;
  final double checkPop;
  final double sheen;

  @override
  Widget build(BuildContext context) {
    final enterSpring = _SplashScreenState._spring(
      cardIn,
      damping: 5.0,
      cycles: 1.25,
    );
    final showBack = flip >= 0.5;
    final flipAngle = flip * math.pi;
    final midLift = math.sin(flipAngle); // Peaks at 1.0 mid-flip.
    final faceFlatness = math.cos(flipAngle).abs();

    // Hard offset shadow flattens naturally as the card passes edge-on at 90°.
    final baseShadow = enterSpring.clamp(0.0, 1.0) * 4.0;
    final shadowOffset = Offset(
      baseShadow * (0.4 + 0.6 * faceFlatness),
      baseShadow * faceFlatness,
    );

    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.0024)
      ..rotateX(showBack ? flipAngle - math.pi : flipAngle);

    final alertWave = (!showBack && alertPulse > 0 && alertPulse < 1)
        ? (alertPulse * 2) % 1.0
        : 0.0;
    final sealScale = showBack
        ? 1.0 + 0.14 * math.sin(checkPop * math.pi)
        : 1.0 + 0.07 * math.sin(alertWave * math.pi);

    return Opacity(
      opacity: (cardIn * 3.0).clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(0, 22 * (1.0 - enterSpring) - 4.0 * midLift),
        child: Transform.scale(
          scale: (0.72 + 0.28 * enterSpring) * (1.0 + 0.055 * midLift),
          alignment: Alignment.bottomLeft,
          child: Transform(
            alignment: Alignment.center,
            transform: matrix,
            child: Container(
              key: const Key('splash-status-card'),
              constraints: BoxConstraints(minWidth: minWidth),
              decoration: BoxDecoration(
                color: PackColors.cream,
                border: Border.all(color: PackColors.logoInk, width: 2),
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(color: PackColors.logoInk, offset: shadowOffset),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 9, 16, 9),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 30,
                            height: 30,
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.center,
                              children: [
                                // Alert ping ring on missing state, confirm burst on checked state.
                                if (!showBack && alertWave > 0)
                                  Positioned.fill(
                                    child: CustomPaint(
                                      painter: _SealRingPainter(
                                        progress: alertWave,
                                        color: PackColors.missing,
                                      ),
                                    ),
                                  ),
                                if (showBack && checkPop > 0 && checkPop < 1)
                                  Positioned.fill(
                                    child: CustomPaint(
                                      painter: _SealRingPainter(
                                        progress: checkPop,
                                        color: PackColors.logoInk,
                                      ),
                                    ),
                                  ),
                                Transform.scale(
                                  scale: sealScale,
                                  child: Container(
                                    width: 30,
                                    height: 30,
                                    decoration: const BoxDecoration(
                                      color: PackColors.logoInk,
                                      shape: BoxShape.circle,
                                    ),
                                    child: showBack
                                        ? CustomPaint(
                                            painter: _CheckPainter(checkDraw),
                                          )
                                        : const Center(
                                            child: Text(
                                              '!',
                                              style: TextStyle(
                                                fontSize: 16,
                                                height: 1,
                                                fontWeight: FontWeight.w800,
                                                color: PackColors.paper,
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          showBack
                              ? const _CardText(
                                  'Order checked',
                                  '5 of 5 items packed',
                                )
                              : const _CardText(
                                  'French fries missing',
                                  '4 of 5 items checked',
                                ),
                        ],
                      ),
                    ),
                    // Subtle celebratory specular sheen sweeping across once verified.
                    if (showBack && sheen > 0 && sheen < 1)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _CardSheenPainter(sheen),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SealRingPainter extends CustomPainter {
  const _SealRingPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    if (fade <= 0.01) return;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = lerpDouble(size.width * 0.48, size.width * 0.92, progress)!;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerpDouble(2.4, 0.8, progress)!
        ..color = color.withValues(alpha: 0.55 * fade),
    );
  }

  @override
  bool shouldRepaint(_SealRingPainter old) =>
      old.progress != progress || old.color != color;
}

class _CardSheenPainter extends CustomPainter {
  const _CardSheenPainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final x = lerpDouble(-size.width * 0.4, size.width * 1.35, progress)!;
    final band = size.width * 0.28;
    final rect = Rect.fromLTWH(x - band / 2, 0, band, size.height);
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          PackColors.paper.withValues(alpha: 0.0),
          PackColors.paper.withValues(alpha: 0.45),
          PackColors.paper.withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.save();
    canvas.transform(Matrix4.skewX(-0.35).storage);
    canvas.drawRect(rect, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CardSheenPainter old) => old.progress != progress;
}

class _CardText extends StatelessWidget {
  const _CardText(this.title, this.detail);

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 14,
            height: 1.2,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
            color: PackColors.logoInk,
          ),
        ),
        Text(
          detail,
          style: const TextStyle(
            fontSize: 11,
            height: 1.25,
            fontWeight: FontWeight.w500,
            color: PackColors.onPaperMuted,
          ),
        ),
      ],
    );
  }
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final path = Path()
      ..moveTo(size.width * 0.28, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.67)
      ..lineTo(size.width * 0.73, size.height * 0.35);
    final paint = Paint()
      ..color = PackColors.paper
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.115
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final metric in path.computeMetrics()) {
      canvas.drawPath(metric.extractPath(0, metric.length * progress), paint);
    }
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.progress != progress;
}

/// Continuously interpolated progress pills driven directly by the splash
/// timeline so every frame stays buttery smooth with zero discrete snaps.
class _FluidProgressPills extends StatelessWidget {
  const _FluidProgressPills({required this.progress});

  final List<double> progress;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < progress.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          _SingleFluidPill(fill: progress[i]),
        ],
      ],
    );
  }
}

class _SingleFluidPill extends StatelessWidget {
  const _SingleFluidPill({required this.fill});

  final double fill;

  @override
  Widget build(BuildContext context) {
    final p = fill.clamp(0.0, 1.0);
    // Gently widens while filling, then rests at a sleek completed capsule width.
    final activeExpand = math.sin(p * math.pi);
    final width = lerpDouble(14.0, 24.0, p)! + 8.0 * activeExpand;

    return Container(
      width: width,
      height: 5.0,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        color: PackColors.logoInk.withValues(alpha: 0.16),
      ),
      alignment: Alignment.centerLeft,
      child: p <= 0.005
          ? const SizedBox.shrink()
          : FractionallySizedBox(
              widthFactor: p,
              heightFactor: 1.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  color: PackColors.logoInk,
                ),
              ),
            ),
    );
  }
}
