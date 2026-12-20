import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/brand_logo.dart';
import '../../app/router.dart';
import '../../app/theme.dart';

/// Launch screen in the website's style (packcheck-blush.vercel.app).
///
/// It opens on the frame the native launch screen shows — the ink mark,
/// 56 points, centred on paper yellow — then the mark spins away, the
/// takeout-bag mascot walks in, the tilted wordmark and tagline rise, and a
/// cream "order checked" card pops in before [HomeScreen].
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
    if (_finished || !mounted || widget.progressOverride != null) return;
    _finished = true;
    final callback = widget.onComplete;
    if (callback != null) {
      callback();
    } else {
      context.go(Routes.home);
    }
  }

  /// Progress through `[begin, end]` of the timeline; finished when motion is
  /// reduced.
  double _phase(double t, double begin, double end, [Curve? curve]) {
    if (_reduceMotion || t >= end) return 1.0;
    if (t <= begin) return 0.0;
    final raw = (t - begin) / (end - begin);
    return curve != null ? curve.transform(raw) : raw;
  }

  @override
  Widget build(BuildContext context) {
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

              // Native launch mark spins a quarter turn and shrinks away.
              final handoff = _phase(t, 0.0, 0.18, Curves.easeInBack);
              final mascotIn = _phase(t, 0.08, 0.40);
              final wordmarkIn = _phase(t, 0.34, 0.56, Curves.easeOutCubic);
              final wordmarkMark = _phase(t, 0.40, 0.66);
              final taglineIn = _phase(t, 0.46, 0.64, Curves.easeOutCubic);
              final cardIn = _phase(t, 0.58, 0.78);
              final checkDraw = _phase(t, 0.66, 0.84, Curves.easeOutCubic);
              final pillsIn = _phase(t, 0.08, 0.24);

              // The mascot bobs and sways as it walks in place.
              final walk = _reduceMotion
                  ? 0.0
                  : math.sin(t * math.pi * 7) * _phase(t, 0.30, 0.45);

              // Three pills fill across appear -> name -> checked.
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
                opacity: _reduceMotion ? Curves.easeOut.transform(t) : 1.0,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SafeArea(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final short = constraints.maxHeight < 620;
                          final mascotSize = short ? 176.0 : 232.0;
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 32,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _Mascot(
                                    size: mascotSize,
                                    entrance: mascotIn,
                                    walk: walk,
                                    cardIn: cardIn,
                                    checkDraw: checkDraw,
                                  ),
                                  SizedBox(height: short ? 18 : 28),
                                  Opacity(
                                    opacity: wordmarkIn,
                                    child: Transform.translate(
                                      offset: Offset(0, 18 * (1 - wordmarkIn)),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: PackLogo(
                                          key: const Key('splash-wordmark'),
                                          scale: short ? 1.2 : 1.45,
                                          markTurns: -0.5 * (1 - wordmarkMark),
                                          markProgress: Curves.easeOutBack
                                              .transform(wordmarkMark)
                                              .clamp(0.0, 1.0),
                                        ),
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: short ? 14 : 18),
                                  Opacity(
                                    opacity: taglineIn,
                                    child: Transform.translate(
                                      offset: Offset(0, 12 * (1 - taglineIn)),
                                      child: const Text(
                                        'Catch mistakes during packing.',
                                        key: Key('splash-tagline'),
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w500,
                                          letterSpacing: -0.2,
                                          color: PackColors.onPaperMuted,
                                        ),
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: short ? 26 : 36),
                                  Opacity(
                                    opacity: pillsIn,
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
                    // Same size and place as the native launch mark.
                    if (handoff < 1.0)
                      Center(
                        child: Transform.rotate(
                          angle: handoff * math.pi / 2,
                          child: Transform.scale(
                            scale: (1 - handoff).clamp(0.0, 1.0),
                            child: const PackLogoMark(
                              key: Key('splash-launch-mark'),
                              size: SplashScreen.nativeMarkSize,
                            ),
                          ),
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

/// The website's mascot with its "order checked" card, as in the site hero.
class _Mascot extends StatelessWidget {
  const _Mascot({
    required this.size,
    required this.entrance,
    required this.walk,
    required this.cardIn,
    required this.checkDraw,
  });

  final double size;
  final double entrance;
  final double walk;
  final double cardIn;
  final double checkDraw;

  @override
  Widget build(BuildContext context) {
    final pop = Curves.easeOutBack.transform(entrance);
    final cardPop = Curves.easeOutBack.transform(cardIn);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: (entrance * 3).clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, 36 * (1 - pop) - 5 * walk.abs()),
                child: Transform.rotate(
                  angle: 0.045 * walk,
                  alignment: Alignment.bottomCenter,
                  child: Transform.scale(
                    scale: 0.6 + 0.4 * pop,
                    alignment: Alignment.bottomCenter,
                    child: Image.asset(
                      'assets/images/mascot.png',
                      key: const Key('splash-mascot'),
                      width: size,
                      height: size,
                      filterQuality: FilterQuality.medium,
                      semanticLabel:
                          'A smiling takeout bag carrying fries and a '
                          'checked receipt',
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: -size * 0.14,
            bottom: size * 0.02,
            child: Opacity(
              opacity: (cardIn * 2.5).clamp(0.0, 1.0),
              child: Transform.scale(
                scale: 0.6 + 0.4 * cardPop,
                alignment: Alignment.bottomLeft,
                child: _CheckedCard(checkDraw: checkDraw),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Cream card with an ink border and hard offset shadow, like the site's
/// `.verified` badge.
class _CheckedCard extends StatelessWidget {
  const _CheckedCard({required this.checkDraw});

  final double checkDraw;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('splash-checked-card'),
      padding: const EdgeInsets.fromLTRB(10, 9, 16, 9),
      decoration: BoxDecoration(
        color: PackColors.cream,
        border: Border.all(color: PackColors.logoInk, width: 2),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(color: PackColors.logoInk, offset: Offset(4, 4)),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
              color: PackColors.logoInk,
              shape: BoxShape.circle,
            ),
            child: CustomPaint(painter: _CheckPainter(checkDraw)),
          ),
          const SizedBox(width: 10),
          const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Order checked',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: PackColors.logoInk,
                ),
              ),
              Text(
                '5 of 5 items packed',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.25,
                  fontWeight: FontWeight.w500,
                  color: PackColors.onPaperMuted,
                ),
              ),
            ],
          ),
        ],
      ),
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
      ..moveTo(size.width * 0.29, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.66)
      ..lineTo(size.width * 0.72, size.height * 0.36);
    final paint = Paint()
      ..color = PackColors.paper
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.11
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final metric in path.computeMetrics()) {
      canvas.drawPath(metric.extractPath(0, metric.length * progress), paint);
    }
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.progress != progress;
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
                  ? PackColors.logoInk
                  : PackColors.logoInk.withValues(alpha: 0.16),
            ),
          ),
        ],
      ],
    );
  }
}
