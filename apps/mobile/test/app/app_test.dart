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

  testWidgets('boots in portrait merchant mode with fake API by default', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: PackCheckApp()));
    await tester.pumpAndSettle();

    expect(find.text('PackCheck'), findsOneWidget);
    expect(find.text('API: fake · http://localhost:8000'), findsOneWidget);
    expect(orientationCalls.last, ['DeviceOrientation.portraitUp']);
  });

  testWidgets('switches to landscape packing mode and back', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: PackCheckApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('open-packing')));
    await tester.pumpAndSettle();
    expect(find.text('Reading receipt…'), findsOneWidget);
    expect(orientationCalls.last, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);

    await tester.longPress(find.byKey(const Key('packing-surface')));
    await tester.pumpAndSettle();
    expect(find.text('PackCheck'), findsOneWidget);
    expect(orientationCalls.last, ['DeviceOrientation.portraitUp']);
  });

  testWidgets('packing demo restarts each time packing mode opens', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: PackCheckApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('open-packing')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(700, 200));
    await tester.pumpAndSettle();
    expect(find.text('Reading receipt…'), findsNothing);

    await tester.longPress(find.byKey(const Key('packing-surface')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open-packing')));
    await tester.pumpAndSettle();
    expect(find.text('Reading receipt…'), findsOneWidget);
  });
}
