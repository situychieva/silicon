import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/app/app.dart';

void main() {
  late List<Object?> orientationCalls;

  setUp(() {
    orientationCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            orientationCalls.add(call.arguments);
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('starts on the animated splash screen before home', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: PackCheckApp()));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    expect(find.byKey(const Key('open-packing')), findsNothing);

    await tester.pumpAndSettle();

    expect(find.byKey(const Key('splash-screen')), findsNothing);
    expect(find.byKey(const Key('open-packing')), findsOneWidget);
    expect(orientationCalls.last, ['DeviceOrientation.portraitUp']);
  });

  testWidgets('boots in portrait merchant mode', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: PackCheckApp()));
    await tester.pumpAndSettle();

    expect(find.text('packcheck'), findsOneWidget);
    expect(find.text('Start packing'), findsOneWidget);
    expect(find.text('Restaurant & menu'), findsOneWidget);
    expect(find.text('Order history'), findsOneWidget);
    expect(find.text('Replay packing photos'), findsNothing);
    expect(find.text('Say item names'), findsNothing);
    expect(
      find.text(
        const bool.fromEnvironment('MOBILECLIP')
            ? 'Receipts and menus are read on this device. Center one photographed item at a time for MobileCLIP. Tap Review for other items.'
            : 'Receipts and menus are read on this device. Tap Review to confirm each packed item.',
      ),
      findsOneWidget,
    );
    expect(orientationCalls.last, ['DeviceOrientation.portraitUp']);
  });

  testWidgets('switches to packing mode and back', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: PackCheckApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('open-packing')));
    await tester.pumpAndSettle();
    expect(find.text('Scan receipt'), findsOneWidget);
    expect(find.text('On-device OCR'), findsOneWidget);
    expect(orientationCalls.last, [
      'DeviceOrientation.portraitUp',
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);

    await tester.tap(find.byTooltip('Home'));
    await tester.pumpAndSettle();
    expect(find.text('packcheck'), findsOneWidget);
    expect(orientationCalls.last, ['DeviceOrientation.portraitUp']);
  });
}
