import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/local_matching/application/matching_lab.dart';
import 'package:packcheck/features/local_matching/data/lab_store.dart';
import 'package:packcheck/features/local_matching/data/model_store.dart';
import 'package:packcheck/features/local_matching/data/reference_views.dart';
import 'package:packcheck/features/local_matching/domain/catalog_index.dart';
import 'package:packcheck/features/local_matching/domain/reference_product.dart';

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

  Uint8List? bundledModel;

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

  group('bundled model', () {
    setUp(() {
      bundledModel = Uint8List.fromList(fakeModel);
    });

    test('first launch installs the model with an empty catalog', () async {
      container.read(matchingLabProvider);
      await until((s) => s.encoderReady);
      final state = container.read(matchingLabProvider);
      expect(state.references, isEmpty);
      expect(state.canQuery, isFalse);
      expect(state.index, isNull);
      expect(File('${root.path}/models/fake.onnx').existsSync(), isTrue);
    });

    test('removes old sample photos and their cached matches', () async {
      final store = LabStore(Directory('${root.path}/lab'));
      const sample = ReferenceProduct(
        id: 25,
        name: 'Bravo juice',
        variant: 'Apple',
        photoFile: '25-ecceaf781df5.jpg',
        photoSha256:
            'ecceaf781df5d743404d95dd87e6310a6c0932eaa6b4d1d89e44a8cbb256f2b4',
      );
      await store.photos.create(recursive: true);
      await store.photo(sample.photoFile).create();
      await store.saveReferences([sample]);
      await store.saveIndex(
        CatalogIndex(
          merchantKey: kLabMerchantKey,
          encoderId: spec.encoderId,
          preprocessingVersion: kIndexPreprocessingVersion,
          entries: [
            IndexEntry(
              productId: sample.id,
              photoSha256: sample.photoSha256,
              vectors: axis(0),
            ),
          ],
        ),
      );

      container.read(matchingLabProvider);
      await until((s) => s.encoderReady && !s.busy && s.indexUpToDate);
      final state = container.read(matchingLabProvider);
      expect(state.references, isEmpty);
      expect(state.canQuery, isFalse);
      expect(state.index!.productCount, 0);
      expect(await store.photo(sample.photoFile).exists(), isFalse);
      expect(await store.loadReferences(), isEmpty);
    });

    test('keeps a sample with a user-supplied photo', () async {
      final store = LabStore(Directory('${root.path}/lab'));
      final photo = await store.savePhoto(1, solidJpeg(20, 30, 40));
      await store.saveReferences([
        ReferenceProduct(
          id: 1,
          name: 'Bravo juice',
          variant: 'Apple',
          photoFile: photo.fileName,
          photoSha256: photo.sha256,
        ),
      ]);
      container.read(matchingLabProvider);
      await until((s) => s.canQuery && !s.busy);
      final state = container.read(matchingLabProvider);
      expect(state.references.single.label, 'Bravo juice · Apple');
      expect(state.index!.productCount, 1);
    });

    test('a bundled model with the wrong hash is not installed', () async {
      bundledModel = Uint8List.fromList(utf8.encode('tampered model!'));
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
        name: '  Coca-Cola  ',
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
        ['Sprite', 'Coca-Cola'],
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
