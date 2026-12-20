import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:packcheck/features/catalog/catalog.dart';
import 'package:packcheck/features/catalog/package_registration.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/data/bag_entry_detector.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/mobile_clip_matcher.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/data/yolo_bag_detector.dart';
import 'package:packcheck/features/packing/domain/bag_frame.dart';
import 'package:packcheck/features/packing/domain/packing_view.dart';
import 'package:sqflite/sqflite.dart';

/// Optional local six-package recording. See tool/replay_bag.sh. No images
/// are committed or sent anywhere. Capture time advances in 100 ms steps.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const stream = bool.fromEnvironment('CAMERA_STREAM');
  const dir = String.fromEnvironment('BAG_FRAMES');
  testWidgets(
    'replay six real deposits with MobileCLIP and YOLOE',
    (tester) async {
      final root = await Directory.systemTemp.createTemp('clip');
      addTearDown(() => root.delete(recursive: true));
      final store = await PackingStore.open(
        databaseFactory,
        inMemoryDatabasePath,
        root,
      );
      addTearDown(store.db.close);
      const refs = bool.fromEnvironment('SECOND_GALLERY')
          ? ['4.5', '9.5', '15.5', '20.4', '24.9', '27.6']
          : ['4.8', '9.8', '15.1', '20.6', '24.7', '27.8'];
      const names = [
        'COCA COLA 0.5 PET',
        'FANTA 0.5 PET',
        'FUSE TEA PERSIK 0.5',
        'KETCHUP CHILI',
        'SARIMSOQLI',
        'PISHLOQLI',
      ];
      for (final t in refs) {
        final bytes = await File('$dir/$t.jpg').readAsBytes();
        await File('${root.path}/$t.jpg')
            .writeAsBytes(await registerPackagePhoto(bytes) ?? bytes);
      }
      await store.saveCatalog('Replay', [
        for (final (i, t) in refs.indexed)
          Product(id: i + 1, name: names[i], photo: '$t.jpg'),
      ]);
      final start = DateTime.now();
      var at = start;
      final cues = <Cue>[];
      final detector = _MeasuredDetector();
      Future<void> prepare(PackingSession session) async {
        await session.load();
        while (session.mobileClip!.busy) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(session.usingMobileClip, isTrue);
      }

      final session = PackingSession(
        store,
        cues.add,
        detector: detector,
        mobileClip: MobileClipMatcher(),
        clock: stream ? DateTime.now : () => at,
      );
      addTearDown(session.dispose);
      await prepare(session);
      await session.manual('clip', {for (var id = 1; id <= 6; id++) id: 1});
      final source = await File('$dir/camera.bgra').open();
      addTearDown(source.close);
      final bytes = Uint8List(720 * 1280 * 4);
      FrameBuffer camera(Uint8List bytes) => FrameBuffer(
        width: 720,
        height: 1280,
        format: FrameFormat.bgra8888,
        planes: [FramePlane(bytes: bytes, bytesPerRow: 720 * 4)],
      );
      final buffer = camera(bytes);
      final pending = <Future<void>>[];
      bool heldOut(int i) =>
          refs.any((t) => (10 * double.parse(t) - i).abs() <= 1);
      var frames = 0;
      // Independently annotated withdrawal through the next pickup. These
      // windows are assertions only. Never supply evidence to the session.
      const windows = [
        (64, 80),
        (114, 130),
        (176, 190),
        (217, 230),
        (254, 269),
        (285, 289),
      ];
      final deposits = <int>[];
      final checks = <int>{};
      const pickups = [40, 90, 145, 200, 243, 273];
      while (await source.readInto(bytes) == bytes.length) {
        final i = frames++;
        if (i < 30) continue; // Printed receipt at the start.
        at = stream
            ? DateTime.now()
            : start.add(Duration(milliseconds: 100 * i));
        final watch = Stopwatch()..start();
        if (stream) {
          // Match the live camera. A slow prediction skips the next sample
          // instead of slowing playback until the model is ready.
          if (session.canDetect) {
            pending.add(
              session.analyze(camera(Uint8List.fromList(bytes)), 0, at),
            );
          }
          final wait = const Duration(milliseconds: 100) - watch.elapsed;
          if (!wait.isNegative) await Future<void>.delayed(wait);
        } else {
          await session.analyze(buffer, 0, at, matchPhoto: !heldOut(i));
        }
        session.tick();
        for (final check in session.checks) {
          if (checks.add(check.id)) {
            debugPrint('Check at ${i / 10}s: ${check.message}');
          }
        }
        final view = session.view;
        final packed = view is VerifiedView
            ? names.length
            : session.lines.where((l) => l.complete).length;
        if (packed > deposits.length) {
          final id = deposits.length;
          expect(packed, id + 1);
          final (start, end) = windows[id];
          expect(i, inInclusiveRange(start, end), reason: names[id]);
          deposits.add(i);
          debugPrint('Packed ${names[id]} at ${i / 10}s');
        }
        if (view is ChecklistView) {
          expect(
            session.lines.where((l) => l.complete).map((l) => l.label),
            names.take(deposits.length),
            reason: 'at ${i / 10}s',
          );
        }
      }
      await Future.wait(pending);
      if (stream) debugPrint('Analyzed ${pending.length} live frames');
      await session.saved;
      final times = detector.times..sort();
      final samples = frames - 30;
      expect(times, isNotEmpty);
      debugPrint(
        'Replay: $samples frames, ${times.length} YOLOE calls, ${deposits.length}/6 packed, ${checks.length} checks, detector median ${times[times.length ~/ 2]} ms, p95 ${times[(times.length * .95).floor()]} ms',
      );
      expect(samples, greaterThan(250));
      expect(times.length, lessThan(samples * .6));
      expect(checks, isEmpty);
      expect(deposits, hasLength(6));
      expect(session.view, isA<VerifiedView>());
      expect(cues, [...List.filled(6, Cue.added), Cue.verified]);
      expect(session.problem, isNull);
      expect(session.storageError, isNull);
      if (stream) return;
      // Reverse the real approaches before release, feeding the raw
      // camera images through matching and detection again at 10 Hz.
      for (final (id, first) in pickups.indexed) {
        final last = windows[id].$1 - 1;
        final abortCues = <Cue>[];
        final abort = PackingSession(
          store,
          abortCues.add,
          mobileClip: MobileClipMatcher(),
          clock: () => at,
        );
        try {
          await prepare(abort);
          await abort.manual('abort-$id', {for (var i = 1; i <= 6; i++) i: 1});
          var approached = false;
          for (final i in [
            for (int i = first; i <= last; i++) i,
            for (int i = last - 1; i >= first; i--) i,
          ]) {
            await source.setPosition(i * bytes.length);
            expect(await source.readInto(bytes), bytes.length);
            at = at.add(const Duration(milliseconds: 100));
            await abort.analyze(buffer, 0, at, matchPhoto: !heldOut(i));
            abort.tick();
            final view = abort.view;
            if (view is ChecklistView && view.caption == 'Packing…') {
              approached = true;
            }
          }
          expect(
            approached,
            isTrue,
            reason: 'pickup ${id + 1} must reach the opening',
          );
          expect(abort.manualOnly, isFalse);
          expect(abort.problem, isNull);
          expect(
            abortCues,
            isNot(contains(Cue.added)),
            reason: 'withdrew item ${id + 1}',
          );
          expect(abortCues, isNot(contains(Cue.verified)));
          await abort.cancel();
        } finally {
          abort.dispose();
        }
      }
      debugPrint('All six simulated withdrawals finished without credit.');
    },
    skip: dir.isEmpty,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}

class _MeasuredDetector implements BagEntryDetector {
  final model = YoloBagDetector();
  final times = <int>[];

  @override
  Future<BagFrame> detect(FrameBuffer frame, int rotation, DateTime at) async {
    final watch = Stopwatch()..start();
    final scene = await model.detect(frame, rotation, at);
    times.add(watch.elapsedMilliseconds);
    return scene;
  }

  @override
  Future<void> close() => model.close();
}
