import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:packcheck/features/packing/data/packing_store.dart';
import 'package:packcheck/features/packing/ui/checklist_screen.dart';
import 'package:packcheck/features/packing/ui/live_screen.dart';
import 'package:sqflite/sqflite.dart';

import 'test_camera.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('receipt without a catalog requires manual review', (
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
    final camera = TestCamera(
      await File('${root.path}/receipt.jpg').writeAsBytes(img.encodeJpg(paper)),
    );
    CameraPlatform.instance = camera;
    addTearDown(() async {
      CameraPlatform.instance = original;
      await camera.frames.close();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [storeProvider.overrideWith((ref) async => store)],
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
        await tester.pump(const Duration(milliseconds: 550));
        if (find.text('Order verified').evaluate().isNotEmpty) break;
      }
    }

    await present(frame, 4);
    expect(find.text('0/2 packed'), findsOneWidget);
    final pie = preview(printLabel('Apple pie'));
    await present(pie, 3);
    expect(find.text('Manual review'), findsOneWidget);
    expect(find.text('0/2 packed'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add_task));
      await tester.pumpAndSettle();
    }
    expect(find.text('Order verified'), findsOneWidget);
    expect((await store.orders(active: false)).single.snapshot.packedUnits, 2);
    expect(camera.captures, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
