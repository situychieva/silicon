import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/brand_logo.dart';
import '../../app/router.dart';
import '../../app/theme.dart';

/// Launch screen in the website's style (packcheck-blush.vercel.app), told
/// as the site's pitch: the problem, then PackCheck.
///
/// It opens on the frame the native launch screen shows — the ink mark,
/// 56 points, centred on paper yellow — and the mark spins away. The startled
/// fries pop up with a "French fries missing" card, hop into the bag, and the
/// takeout-bag mascot walks in carrying them as the card turns to "Order
/// checked". The tilted wordmark and tagline rise before [HomeScreen].
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    this.onComplete,
    this.duration = const Duration(milliseconds: 3200),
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
  /// reduced, so the screen shows its last frame.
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
              final handoff = _phase(t, 0.0, 0.12, Curves.easeInBack);

              // Act one: the fries are missing.
              final friesIn = _phase(t, 0.04, 0.20);
              final friesOut = _phase(t, 0.42, 0.52, Curves.easeInCubic);
              final panic = _phase(t, 0.18, 0.24) * (1 - _phase(t, 0.40, 0.46));
              final shake = math.sin(t * math.pi * 36) * panic;
              final cardIn = _phase(t, 0.12, 0.24);

              // Act two: the bag arrives with them and the order checks out.
              final mascotIn = _phase(t, 0.46, 0.64);
              final walk = math.sin(t * math.pi * 9) * _phase(t, 0.60, 0.70);
              final resolve = _phase(t, 0.52, 0.62, Curves.easeInOut);
              final checkDraw = _phase(t, 0.56, 0.70, Curves.easeOutCubic);

              final wordmarkIn = _phase(t, 0.62, 0.80, Curves.easeOutCubic);
              final wordmarkMark = _phase(t, 0.66, 0.88);
              final taglineIn = _phase(t, 0.72, 0.88, Curves.easeOutCubic);
              final pillsIn = _phase(t, 0.06, 0.18);

              // Three pills fill across missing -> checked -> PackCheck.
              final litSegments = _reduceMotion
                  ? 3
                  : (t >= 0.70
                        ? 3
                        : t >= 0.52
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
                          final stageSize = short ? 176.0 : 232.0;
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 32,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _Stage(
                                    size: stageSize,
                                    friesIn: friesIn,
                                    friesOut: friesOut,
                                    shake: shake,
                                    mascotIn: mascotIn,
                                    walk: walk,
                                    cardIn: cardIn,
                                    resolve: resolve,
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

/// The site's two hero illustrations on one stage: the startled fries, then
/// the takeout-bag mascot, with the status card over the bottom-left corner.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.size,
    required this.friesIn,
    required this.friesOut,
    required this.shake,
    required this.mascotIn,
    required this.walk,
    required this.cardIn,
    required this.resolve,
    required this.checkDraw,
  });

  final double size;
  final double friesIn;
  final double friesOut;
  final double shake;
  final double mascotIn;
  final double walk;
  final double cardIn;
  final double resolve;
  final double checkDraw;

  @override
  Widget build(BuildContext context) {
    final friesPop = Curves.easeOutBack.transform(friesIn);
    final mascotPop = Curves.easeOutBack.transform(mascotIn);
    final cardPop = Curves.easeOutBack.transform(cardIn);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (friesIn > 0 && friesOut < 1)
            Positioned.fill(
              child: Opacity(
                opacity: ((friesIn * 3).clamp(0.0, 1.0) * (1 - friesOut)).clamp(
                  0.0,
                  1.0,
                ),
                child: Transform.translate(
                  // Hops up and away into the bag.
                  offset: Offset(
                    size * 0.08 * friesOut,
                    30 * (1 - friesPop) - size * 0.22 * friesOut,
                  ),
                  child: Transform.rotate(
                    angle: 0.06 * shake + 0.5 * friesOut,
                    alignment: Alignment.bottomCenter,
                    child: Transform.scale(
                      scale: (0.6 + 0.4 * friesPop) * (1 - 0.55 * friesOut),
                      alignment: Alignment.bottomCenter,
                      child: _Art(
                        'assets/images/fries.png',
                        key: const Key('splash-fries'),
                        size: size * 0.9,
                        label:
                            'A startled carton of fries waving for attention',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (mascotIn > 0)
            Positioned.fill(
              child: Opacity(
                opacity: (mascotIn * 3).clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, 36 * (1 - mascotPop) - 5 * walk.abs()),
                  child: Transform.rotate(
                    angle: 0.045 * walk,
                    alignment: Alignment.bottomCenter,
                    child: Transform.scale(
                      scale: 0.6 + 0.4 * mascotPop,
                      alignment: Alignment.bottomCenter,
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
          Positioned(
            left: -size * 0.14,
            bottom: size * 0.02,
            child: Opacity(
              opacity: (cardIn * 2.5).clamp(0.0, 1.0),
              child: Transform.scale(
                scale: 0.6 + 0.4 * cardPop,
                alignment: Alignment.bottomLeft,
                // Flips over on its horizontal axis as the message changes.
                child: Transform.scale(
                  scaleX: 1,
                  scaleY: math.cos(resolve * math.pi).abs(),
                  child: _StatusCard(
                    checked: resolve >= 0.5,
                    checkDraw: checkDraw,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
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

/// Cream card with an ink border and hard offset shadow, like the site's
/// status badge: "French fries missing", or "Order checked" once [checked].
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.checked, required this.checkDraw});

  final bool checked;
  final double checkDraw;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('splash-status-card'),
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
            child: checked
                ? CustomPaint(painter: _CheckPainter(checkDraw))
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
          const SizedBox(width: 10),
          checked
              ? const _CardText('Order checked', '5 of 5 items packed')
              : const _CardText('French fries missing', '4 of 5 items checked'),
        ],
      ),
    );
  }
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
