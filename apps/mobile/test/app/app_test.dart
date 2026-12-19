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
    expect(find.text('REMAINING'), findsOneWidget);
    expect(orientationCalls.last, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);

    await tester.tap(find.byKey(const Key('exit-packing')));
    await tester.pumpAndSettle();
    expect(find.text('PackCheck'), findsOneWidget);
    expect(orientationCalls.last, ['DeviceOrientation.portraitUp']);
  });
}
