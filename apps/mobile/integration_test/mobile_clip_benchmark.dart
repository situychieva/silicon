// Run with flutter drive in profile mode. Keep generated inputs independent
// of camera hardware so different versions can replay the same presentations.
import 'dart:async';
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/packing/application/providers.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/data/bag_entry_detector.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/mobile_clip_matcher.dart';
import 'package:packcheck/features/packing/domain/bag_frame.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/ui/live_screen.dart';
import 'package:sqflite/sqflite.dart';

import '../test/support/bag_scene.dart';
import '../test/support/package_photo.dart';
import 'test_camera.dart';

// Keep transfer timing reproducible. Exercise the live recognition and
// counting code, supplying only the bag detector's observations.
class _DemoBag implements BagEntryDetector {
  Iterator<Pose>? _poses;

  void deposit() => _poses = entry.iterator;

  @override
  Future<BagFrame> detect(FrameBuffer frame, int rotation, DateTime at) async {
    final poses = _poses;
    if (poses != null && poses.moveNext()) return scene(at, poses.current);
    return scene(at, Pose.held);
  }

  @override
  Future<void> close() async {}
}

CameraImageData _frame(img.Image photo) {
  final image = img.Image(width: 720, height: 1280);
  img.compositeImage(image, img.copyResize(photo, width: 720), dstY: 280);
  return CameraImageData(
    format: const CameraImageFormat(ImageFormatGroup.bgra8888, raw: 0),
    width: image.width,
    height: image.height,
    planes: [
      CameraImagePlane(
        bytes: image.getBytes(order: img.ChannelOrder.bgra),
        bytesPerRow: image.width * 4,
      ),
    ],
  );
}

Map<String, num> _stats(List<int> us) {
  final sorted = us.toList()..sort();
  return {
    'n': sorted.length,
    'p50_ms': sorted[(sorted.length * .5).ceil() - 1] / 1000,
    'p95_ms': sorted[(sorted.length * .95).ceil() - 1] / 1000,
  };
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const minutes = int.fromEnvironment('CLIP_SOAK_MINUTES');
  const full = bool.fromEnvironment('CLIP_FULL') || minutes > 0;
  const trials = int.fromEnvironment(
    'CLIP_TRIALS',
    defaultValue: full ? 20 : 5,
  );
  const sizes = full ? [6, 31, 100] : [6];
  final report = <String, dynamic>{};
  binding.reportData = report;
  for (final size in sizes) {
    testWidgets('MobileCLIP with $size products', (tester) async {
      expect(trials, isPositive);
      final root = await Directory.systemTemp.createTemp('clip_bench');
      addTearDown(() => root.delete(recursive: true));
      final store = await PackingStore.open(
        databaseFactory,
        inMemoryDatabasePath,
        root,
      );
      addTearDown(store.db.close);
      final red = packagePhoto(), blue = packagePhoto(blue: true);
      await File('${root.path}/a.jpg').writeAsBytes(img.encodeJpg(red));
      await File('${root.path}/b.jpg').writeAsBytes(img.encodeJpg(blue));
      // Tied distractors exercise ambiguity and all nine views per product.
      await store.saveCatalog('Test', [
        Product(id: 1, name: 'Target', photo: 'a.jpg'),
        for (var i = 2; i <= size; i++)
          Product(id: i, name: 'Other $i', photo: 'b.jpg'),
      ]);
      final camera = TestCamera();
      final original = CameraPlatform.instance;
      CameraPlatform.instance = camera;
      addTearDown(() async {
        CameraPlatform.instance = original;
        await camera.frames.close();
      });
      final matcher = MobileClipMatcher();
      final bag = _DemoBag();
      final session = PackingSession(
        store,
        (_) {},
        mobileClip: matcher,
        detector: bag,
      );
      await session.load();
      final soak = Duration(minutes: size == 100 ? minutes : 0);
      // Keep one order open for the entire run, including the last unit.
      final quantity = trials + 1 + soak.inSeconds;
      await session.manual('1', {1: quantity, 2: 1});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storeProvider.overrideWith((_) async => store),
            sessionProvider.overrideWith((_) => session),
          ],
          child: const MaterialApp(home: LiveScreen()),
        ),
      );
      final setup = Stopwatch()..start();
      while (matcher.busy || !camera.frames.hasListener) {
        expect(setup.elapsed, lessThan(const Duration(minutes: 2)));
        await tester.pump(const Duration(milliseconds: 50));
        expect(session.problem, isNull);
      }
      expect(matcher.ready, isTrue);
      final target = _frame(red), other = _frame(blue);
      var current = other;
      final prep = <int>[], encode = <int>[], rank = <int>[], latency = <int>[];
      final detection = <int>[];
      matcher.onSample = (a, b, c) {
        prep.add(a);
        encode.add(b);
        rank.add(c);
      };
      final clock = Stopwatch()..start();
      final stream = Timer.periodic(const Duration(microseconds: 33333), (_) {
        camera.frames.add(current);
      });
      try {
        var windowStart = 0;
        for (var i = 0; i < trials || clock.elapsed < soak; i++) {
          // Vary the phase relative to the camera and matcher clocks.
          await Future<void>.delayed(
            Duration(milliseconds: (i == 0 ? 600 : 3150) + i * 137 % 491),
          );
          expect(session.lines.first.packed, i);
          expect(session.lines.last.packed, 0);
          final start = clock.elapsedMicroseconds;
          current = target;
          final detected = find.text('Product detected · Target');
          while (detected.evaluate().isEmpty &&
              clock.elapsedMicroseconds - start < 3000000) {
            await Future<void>.delayed(const Duration(milliseconds: 8));
          }
          detection.add(clock.elapsedMicroseconds - start);
          expect(detected, findsOneWidget);
          expect(session.lines.first.packed, i);
          bag.deposit();
          current = other;
          final count = find.text('${i + 1}/$quantity');
          while (count.evaluate().isEmpty &&
              clock.elapsedMicroseconds - start < 3000000) {
            await Future<void>.delayed(const Duration(milliseconds: 8));
          }
          latency.add(clock.elapsedMicroseconds - start);
          expect(count, findsOneWidget);
          expect(session.lines.first.packed, i + 1);
          expect(session.lines.last.packed, 0);
          if (latency.length == trials ||
              (i >= trials && clock.elapsed >= soak)) {
            final elapsed = clock.elapsedMicroseconds;
            final key = i < trials
                ? '$size'
                : '$size at ${clock.elapsed.inSeconds}s';
            report[key] = {
              'preprocess': _stats(prep),
              'inference': _stats(encode),
              'ranking': _stats(rank),
              'samples_per_second': prep.length * 1e6 / (elapsed - windowStart),
              'presentation_to_detection': _stats(detection),
              'presentation_to_simulated_count': _stats(latency),
            };
            debugPrint('MobileCLIP $key: ${report[key]}');
            windowStart = elapsed;
            prep.clear();
            encode.clear();
            rank.clear();
            detection.clear();
            latency.clear();
          }
        }
      } finally {
        stream.cancel();
        await session.saved;
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }, timeout: const Timeout(Duration(hours: 1)));
  }
}
