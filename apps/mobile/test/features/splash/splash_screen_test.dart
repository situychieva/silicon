import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/app/brand_logo.dart';
import 'package:packcheck/app/theme.dart';
import 'package:packcheck/features/splash/splash_screen.dart';

void main() {
  testWidgets('plays animated splash timeline and invokes onComplete once', (
    tester,
  ) async {
    var completions = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: SplashScreen(onComplete: () => completions++),
      ),
    );

    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    expect(find.byKey(const Key('splash-launch-mark')), findsOneWidget);
    expect(find.byKey(const Key('splash-mascot')), findsOneWidget);
    expect(find.text('packcheck'), findsOneWidget);
    expect(find.text('Catch mistakes during packing.'), findsOneWidget);
    expect(find.text('Order checked'), findsOneWidget);
    expect(completions, 0);

    // Mid-animation: still on splash, not yet complete.
    await tester.pump(const Duration(milliseconds: 1000));
    expect(completions, 0);

    // Finish full animation timeline.
    await tester.pumpAndSettle();
    expect(completions, 1);
  });

  testWidgets('tapping splash skips immediately without duplicate callbacks', (
    tester,
  ) async {
    var completions = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: SplashScreen(onComplete: () => completions++),
      ),
    );

    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('splash-screen')));
    await tester.tap(find.byKey(const Key('splash-screen')));
    await tester.pumpAndSettle();

    expect(completions, 1);
  });

  testWidgets('respects reduced motion via MediaQuery.disableAnimations', (
    tester,
  ) async {
    var completions = 0;

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: buildTheme(),
          home: SplashScreen(onComplete: () => completions++),
        ),
      ),
    );

    // Everything is in its final place: no launch mark to spin away.
    expect(find.byKey(const Key('splash-launch-mark')), findsNothing);
    expect(find.byKey(const Key('splash-checked-card')), findsOneWidget);

    // Completes in the shortened 350ms reduced-motion fade window.
    await tester.pump(const Duration(milliseconds: 400));
    expect(completions, 1);
  });

  testWidgets('renders cleanly across key animation phases and small phones', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(320, 568) * 2;
    addTearDown(tester.view.reset);

    for (final progress in [0.0, 0.22, 0.44, 0.65, 0.92, 1.0]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: SplashScreen(
            key: ValueKey(progress),
            progressOverride: progress,
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('splash-mascot')), findsOneWidget);
      expect(
        find.byKey(const Key('splash-launch-mark')),
        progress < 0.18 ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('brand logo widgets render at icon and hero sizes', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(
          body: Column(
            children: [
              PackLogoMark(size: 20),
              PackLogoMark(size: 96, progress: 0.5),
              PackLogoBadge(size: 72),
              PackLogo(scale: 1.0),
            ],
          ),
        ),
      ),
    );

    expect(find.text('packcheck'), findsOneWidget);
    expect(find.bySemanticsLabel('PackCheck logo'), findsOneWidget);
    expect(find.byType(PackLogoMark), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });
}
