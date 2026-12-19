import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/local_matching/application/demo_catalog.dart';
import 'package:packcheck/features/local_matching/application/matching_lab.dart';
import 'package:packcheck/features/local_matching/data/lab_store.dart';
import 'package:packcheck/features/local_matching/data/model_store.dart';

import 'fakes.dart';

void main() {
  late Directory root;
  late ProviderContainer container;
  late MeanColorEncoder encoder;

  final fakeModel = utf8.encode('not really onnx');
  final spec = ModelSpec(
    encoderId: 'fake-model',
    fileName: 'fake.onnx',
    url: Uri.parse('https://example.invalid/fake.onnx'),
    sha256: sha256.convert(fakeModel).toString(),
    bytes: fakeModel.length,
  );

  // Shipped with the app in the "demo" tests.
  Uint8List? bundledModel;
  List<DemoProduct>? demo;

  ProviderContainer makeContainer() => ProviderContainer(
    overrides: [
      labEnvironmentProvider.overrideWith(
        (ref) async => LabEnvironment(
          store: LabStore(Directory('${root.path}/lab')),
          models: ModelStore(
            directory: Directory('${root.path}/models'),
            spec: spec,
          ),
          inbox: Directory('${root.path}/inbox'),
          bundledModel: () async => bundledModel,
          demoCatalog: demo == null ? null : () async => demo!,
        ),
      ),
      encoderFactoryProvider.overrideWithValue(
        (model, backend) async => encoder = MeanColorEncoder(id: 'fake-model'),
      ),
    ],
  );

  Future<void> until(bool Function(LabState s) done) async {
    for (var i = 0; i < 500; i++) {
      if (done(container.read(matchingLabProvider))) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('Timed out; state: ${container.read(matchingLabProvider).message}');
  }

  setUp(() async {
    bundledModel = null;
    demo = null;
    root = await Directory.systemTemp.createTemp('matching_lab_test');
    container = makeContainer();
  });

  tearDown(() async {
    container.dispose();
    await root.delete(recursive: true);
  });

  test('without a model, asks for a download', () async {
    container.read(matchingLabProvider);
    await until((s) => s.model != ModelStatus.checking);
    expect(container.read(matchingLabProvider).model, ModelStatus.missing);
  });

  test('a model copied into the inbox is verified and adopted', () async {
    await Directory('${root.path}/inbox').create();
    await File('${root.path}/inbox/fake.onnx').writeAsBytes(fakeModel);
    container.read(matchingLabProvider);
    await until((s) => s.encoderReady);
    expect(File('${root.path}/models/fake.onnx').existsSync(), isTrue);
  });

  test('a corrupt inbox model is ignored', () async {
    await Directory('${root.path}/inbox').create();
    await File('${root.path}/inbox/fake.onnx').writeAsString('tampered!!!!!!!');
    container.read(matchingLabProvider);
    await until((s) => s.model != ModelStatus.checking);
    expect(container.read(matchingLabProvider).model, ModelStatus.missing);
  });

  group('demo app', () {
    setUp(() {
      container.dispose();
      bundledModel = Uint8List.fromList(fakeModel);
      demo = [
        DemoProduct(
          name: 'Juice',
          variant: 'Orange',
          photo: solidJpeg(240, 140, 0),
        ),
        DemoProduct(name: 'Milk', photo: solidJpeg(230, 230, 240)),
        DemoProduct(
          name: 'Yoghurt',
          variant: 'Blueberry',
          photo: solidJpeg(60, 40, 160),
        ),
      ];
      container = makeContainer();
    });

    test('first launch installs the bundled model, loads the demo catalog '
        'and builds the index without a tap', () async {
      container.read(matchingLabProvider);
      await until((s) => s.canQuery && !s.busy);
      final state = container.read(matchingLabProvider);
      expect(state.references.map((p) => p.label), [
        'Juice · Orange',
        'Milk',
        'Yoghurt · Blueberry',
      ]);
      expect(state.indexUpToDate, isTrue);
      expect(state.index!.vectorCount, 3 * 21);
      expect(File('${root.path}/models/fake.onnx').existsSync(), isTrue);
    });

    test('an emptied catalog stays empty after a restart; the demo can be '
        'loaded again on request', () async {
      container.read(matchingLabProvider);
      await until((s) => s.canQuery && !s.busy);
      final lab = container.read(matchingLabProvider.notifier);
      for (final p in [...container.read(matchingLabProvider).references]) {
        await lab.removeProduct(p.id);
      }
      container.dispose();

      container = makeContainer();
      container.read(matchingLabProvider);
      await until((s) => s.encoderReady);
      expect(container.read(matchingLabProvider).references, isEmpty);

      await container.read(matchingLabProvider.notifier).loadDemoCatalog();
      final state = container.read(matchingLabProvider);
      expect(state.references, hasLength(3));
      expect(state.indexUpToDate, isTrue);
    });

    test('a bundled model with the wrong hash is not installed', () async {
      container.dispose();
      bundledModel = Uint8List.fromList(utf8.encode('tampered model!'));
      container = makeContainer();
      container.read(matchingLabProvider);
      await until((s) => s.model != ModelStatus.checking);
      expect(container.read(matchingLabProvider).model, ModelStatus.missing);
    });
  });

  group('with a model', () {
    setUp(() async {
      await Directory('${root.path}/models').create(recursive: true);
      await File('${root.path}/models/fake.onnx').writeAsBytes(fakeModel);
      container.read(matchingLabProvider);
      await until((s) => s.encoderReady);
    });

    test('adds products, builds the index and shortlists photos', () async {
      final lab = container.read(matchingLabProvider.notifier);
      await lab.addProduct(
        name: 'Coca-Cola',
        variant: '0.5 L',
        photo: solidJpeg(220, 20, 20),
      );
      await lab.addProduct(name: 'Sprite', photo: solidJpeg(20, 200, 40));
      expect(container.read(matchingLabProvider).indexUpToDate, isFalse);

      await lab.buildIndex();
      var state = container.read(matchingLabProvider);
      expect(state.index!.productCount, 2);
      expect(state.index!.vectorCount, 42);
      expect(state.indexUpToDate, isTrue);
      expect(state.lastBuild!.encoded, 2);

      await lab.testPhotos([
        (name: 'held-sprite.jpg', bytes: solidJpeg(30, 190, 50)),
        (name: 'held-cola.jpg', bytes: solidJpeg(200, 30, 30)),
      ]);
      state = container.read(matchingLabProvider);
      expect(
        state.photoResults.map(
          (r) => state.labels[r.shortlist.best!.productId],
        ),
        ['Sprite', 'Coca-Cola · 0.5 L'],
      );

      // Every analyzed image is a JSON line after the session header.
      final lines = await File(state.logPath!).readAsLines();
      final records = [for (final l in lines) jsonDecode(l) as Map];
      expect(records.first['type'], 'session');
      expect(records.first['encoder'], 'fake-model');
      final frames = records.where((r) => r['type'] == 'frame').toList();
      expect(frames.map((f) => f['source_name']), [
        'held-sprite.jpg',
        'held-cola.jpg',
      ]);
      expect((frames.first['top'] as List).first['label'], 'Sprite');
    });

    test('the index survives a restart and only changed photos are '
        're-encoded', () async {
      final lab = container.read(matchingLabProvider.notifier);
      await lab.addProduct(name: 'A', photo: solidJpeg(220, 20, 20));
      await lab.addProduct(name: 'B', photo: solidJpeg(20, 20, 220));
      await lab.buildIndex();
      container.dispose();

      container = makeContainer();
      container.read(matchingLabProvider);
      await until((s) => s.encoderReady && s.index != null);
      var state = container.read(matchingLabProvider);
      expect(state.references, hasLength(2));
      expect(state.indexUpToDate, isTrue);

      final restarted = container.read(matchingLabProvider.notifier);
      await restarted.replacePhoto(
        state.references.last.id,
        solidJpeg(20, 200, 20),
      );
      expect(container.read(matchingLabProvider).indexUpToDate, isFalse);
      await restarted.buildIndex();
      state = container.read(matchingLabProvider);
      expect(state.lastBuild!.kept, 1);
      expect(state.lastBuild!.encoded, 1);
      expect(encoder.calls, 21);
    });

    test('removing a product removes it from the next build', () async {
      final lab = container.read(matchingLabProvider.notifier);
      await lab.addProduct(name: 'A', photo: solidJpeg(220, 20, 20));
      await lab.addProduct(name: 'B', photo: solidJpeg(20, 20, 220));
      await lab.buildIndex();
      await lab.removeProduct(1);
      await lab.buildIndex();
      final state = container.read(matchingLabProvider);
      expect(state.index!.productCount, 1);
      expect(state.lastBuild!.removed, 1);
      expect(Directory('${root.path}/lab/photos').listSync(), hasLength(1));
    });
  });
}
