import 'dart:async';
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/features/packing/application/providers.dart';
import 'package:packcheck/features/packing/application/session.dart';
import 'package:packcheck/features/packing/data/bag_entry_detector.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/domain/bag_frame.dart';
import 'package:packcheck/features/packing/ui/checklist_screen.dart';
import 'package:packcheck/features/packing/ui/live_screen.dart';
import 'package:sqflite/sqflite.dart';

import '../test/support/bag_scene.dart';

/// The printed test image contains only text. Supply synthetic bag images
/// and hand masks for the simulated deposits and use real camera, OCR and session code.
class _Bag implements BagEntryDetector {
  Pose pose = Pose.empty;
  @override
  Future<BagFrame> detect(FrameBuffer frame, int rotation, DateTime at) async =>
      scene(at, pose);
  @override
  Future<void> close() async {}
}

/// Feed the real scanner a preview and still on simulators without a camera.
/// Capture, native OCR, validation, persistence and the view change run normally.
class _ReceiptCamera extends CameraPlatform {
  _ReceiptCamera(this.photo);
  final File photo;
  final frames = StreamController<CameraImageData>.broadcast();
  int captures = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async => [
    const CameraDescription(
      name: 'test',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 0,
    ),
  ];

  @override
  Future<int> createCameraWithSettings(
    CameraDescription camera,
    MediaSettings settings,
  ) async => 1;

  @override
  Future<void> initializeCamera(
    int id, {
    ImageFormatGroup? imageFormatGroup,
  }) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int id) => Stream.value(
    CameraInitializedEvent(
      id,
      1200,
      900,
      ExposureMode.auto,
      false,
      FocusMode.auto,
      false,
    ),
  );

  @override
  Stream<CameraErrorEvent> onCameraError(int id) =>
      StreamController<CameraErrorEvent>().stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      const Stream.empty();

  @override
  Future<void> lockCaptureOrientation(
    int id,
    DeviceOrientation orientation,
  ) async {}

  @override
  Future<void> setFlashMode(int id, FlashMode mode) async {}

  @override
  bool supportsImageStreaming() => true;

  @override
  Stream<CameraImageData> onStreamedFrameAvailable(
    int id, {
    CameraImageStreamOptions? options,
  }) => frames.stream;

  @override
  Widget buildPreview(int id) => const SizedBox.expand();

  @override
  Future<XFile> takePicture(int id) async {
    captures++;
    return XFile(photo.path);
  }

  @override
  Future<void> dispose(int id) async {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('receipt to verified order without a tap or a catalog', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('automatic_receipt');
    addTearDown(() => root.delete(recursive: true));
    final store = await PackingStore.open(
      databaseFactory,
      inMemoryDatabasePath,
      root,
    );
    addTearDown(store.db.close);
    img.Image printLabel(String text) {
      final paper = img.Image(width: 900, height: 1200);
      img.fill(paper, color: img.ColorRgb8(145, 145, 145));
      img.drawString(
        paper,
        text,
        font: img.arial48,
        x: 300,
        y: 540,
        color: img.ColorRgb8(15, 15, 15),
      );
      return paper;
    }

    CameraImageData preview(img.Image image) => CameraImageData(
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
    final paper = printLabel('2 x Apple pie');
    final frame = preview(paper);
    final original = CameraPlatform.instance;
    final camera = _ReceiptCamera(
      await File('${root.path}/receipt.jpg').writeAsBytes(img.encodeJpg(paper)),
    );
    CameraPlatform.instance = camera;
    addTearDown(() async {
      CameraPlatform.instance = original;
      await camera.frames.close();
    });
    final bag = _Bag();
    final session = PackingSession(store, (_) {}, detector: bag);
    await session.load();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storeProvider.overrideWith((ref) async => store),
          sessionProvider.overrideWith((_) => session),
        ],
        child: const MaterialApp(home: LiveScreen()),
      ),
    );
    expect(find.text('Scan receipt'), findsOneWidget);
    var detected = false;
    for (var i = 0; i < 60; i++) {
      camera.frames.add(frame);
      await tester.pump(const Duration(milliseconds: 260));
      detected |= find.text('Receipt detected').evaluate().isNotEmpty;
      if (find.byType(ChecklistOverlay).evaluate().isNotEmpty) break;
    }
    expect(detected, isTrue);
    expect(camera.captures, 1);
    expect(find.byType(ChecklistOverlay), findsOneWidget);
    expect(find.text('Apple pie'), findsOneWidget);
    expect(find.text('0/2 packed'), findsOneWidget);
    final saved = (await store.orders(active: true)).single.snapshot;
    expect(saved.totalUnits, 2);
    expect(saved.packedUnits, 0);
    Future<void> present(CameraImageData image, int frames) async {
      for (var i = 0; i < frames; i++) {
        camera.frames.add(image);
        await tester.pump(const Duration(milliseconds: 210));
        if (find.text('Order verified').evaluate().isNotEmpty) break;
      }
    }

    await present(frame, 4);
    expect(find.text('0/2 packed'), findsOneWidget);
    final pie = preview(printLabel('Apple pie'));
    Future<void> deposit() async {
      bag.pose = Pose.held;
      await present(pie, 10);
      expect(find.textContaining('Product detected'), findsOneWidget);
      for (final pose in entry) {
        bag.pose = pose;
        await present(pie, 1);
      }
    }

    bag.pose = Pose.held;
    await present(pie, 6);
    expect(find.text('0/2 packed'), findsOneWidget);
    await deposit();
    expect(find.text('1/2 packed'), findsOneWidget);
    bag.pose = Pose.empty;
    await present(preview(printLabel('')), 14);
    await deposit();
    expect(find.text('Order verified'), findsOneWidget);
    expect((await store.orders(active: false)).single.snapshot.packedUnits, 2);
    expect(camera.captures, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
