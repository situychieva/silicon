import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../data/image_encoder.dart';
import '../data/lab_store.dart';
import '../data/match_log.dart';
import '../data/model_store.dart';
import '../data/preprocessing.dart';
import '../data/reference_views.dart';
import '../domain/catalog_index.dart';
import '../domain/reference_product.dart';
import 'demo_catalog.dart';
import 'index_builder.dart';

/// Until restaurant setup (mobile plan item 3) stores a `merchant_id`, the
/// lab keeps one local catalog.
const kLabMerchantKey = 'lab';

/// Directories and stores the lab works with. Overridden in tests.
class LabEnvironment {
  const LabEnvironment({
    required this.store,
    required this.models,
    required this.inbox,
    this.bundledModel,
    this.demoCatalog,
  });

  final LabStore store;
  final ModelStore models;

  /// Where a manually copied model file is picked up from.
  final Directory inbox;

  /// The model shipped inside the app, if the build included it
  /// (`tool/fetch_model.sh`).
  final Future<Uint8List?> Function()? bundledModel;

  /// Products loaded on first launch so the lab works without setup.
  final Future<List<DemoProduct>> Function()? demoCatalog;
}

final labEnvironmentProvider = FutureProvider<LabEnvironment>((ref) async {
  final docs = await getApplicationDocumentsDirectory();
  final support = await getApplicationSupportDirectory();
  // iOS: Documents is visible in Finder and the Files app (Info.plist
  // UIFileSharingEnabled). Android: app-specific external storage, reachable
  // with `adb pull /sdcard/Android/data/uz.packcheck.packcheck/files/...`.
  final shared = Platform.isAndroid
      ? (await getExternalStorageDirectory() ?? docs)
      : docs;
  return LabEnvironment(
    store: LabStore(Directory('${shared.path}/local-matching')),
    models: ModelStore(
      directory: Directory('${support.path}/models'),
      spec: mobileClipS0,
    ),
    inbox: shared,
    bundledModel: () => loadBundledModel(rootBundle, mobileClipS0),
    demoCatalog: () => loadDemoCatalog(rootBundle),
  );
});

typedef EncoderFactory = Future<ImageEncoder> Function(
  File model,
  EncoderBackend backend,
);

final encoderFactoryProvider = Provider<EncoderFactory>(
  (ref) =>
      (model, backend) => OnnxImageEncoder.open(
        modelPath: model.path,
        encoderId: encoderIdFor(mobileClipS0, backend),
        backend: backend,
      ),
);

/// Accelerated runtimes may compute at lower precision, so their vectors get
/// their own index.
String encoderIdFor(ModelSpec spec, EncoderBackend backend) =>
    switch (backend) {
      EncoderBackend.cpu => spec.encoderId,
      EncoderBackend.accelerated =>
        '${spec.encoderId}+${Platform.isIOS ? 'coreml' : 'xnnpack'}',
    };

enum ModelStatus { checking, missing, downloading, ready, failed }

/// The shortlist for one query image, with the exact crop the encoder saw.
class QueryResult {
  const QueryResult({
    required this.name,
    required this.cropPng,
    required this.shortlist,
    required this.timing,
  });

  final String name;
  final Uint8List cropPng;
  final Shortlist shortlist;
  final FrameTiming timing;
}

class LabState {
  const LabState({
    this.model = ModelStatus.checking,
    this.downloadProgress,
    this.backend = EncoderBackend.cpu,
    this.encoderId,
    this.references = const [],
    this.index,
    this.building,
    this.lastBuild,
    this.photoResults = const [],
    this.busy = false,
    this.message,
    this.logPath,
  });

  final ModelStatus model;
  final double? downloadProgress;
  final EncoderBackend backend;

  /// Set once the encoder session is open.
  final String? encoderId;
  final List<ReferenceProduct> references;
  final CatalogIndex? index;
  final IndexBuildProgress? building;
  final IndexBuildReport? lastBuild;
  final List<QueryResult> photoResults;
  final bool busy;

  /// Latest error or notice to show once.
  final String? message;
  final String? logPath;

  bool get encoderReady => encoderId != null;

  /// Products whose current photo has vectors in the index.
  int get indexedCount => references
      .where((p) => index?[p.id]?.photoSha256 == p.photoSha256)
      .length;

  bool get indexUpToDate =>
      index != null &&
      indexedCount == references.length &&
      index!.productCount == references.length;

  bool get canQuery => encoderReady && (index?.productCount ?? 0) > 0;

  Map<int, String> get labels => {for (final p in references) p.id: p.label};

  LabState copyWith({
    ModelStatus? model,
    double? Function()? downloadProgress,
    EncoderBackend? backend,
    String? Function()? encoderId,
    List<ReferenceProduct>? references,
    CatalogIndex? Function()? index,
    IndexBuildProgress? Function()? building,
    IndexBuildReport? Function()? lastBuild,
    List<QueryResult>? photoResults,
    bool? busy,
    String? Function()? message,
    String? Function()? logPath,
  }) => LabState(
    model: model ?? this.model,
    downloadProgress: downloadProgress != null
        ? downloadProgress()
        : this.downloadProgress,
    backend: backend ?? this.backend,
    encoderId: encoderId != null ? encoderId() : this.encoderId,
    references: references ?? this.references,
    index: index != null ? index() : this.index,
    building: building != null ? building() : this.building,
    lastBuild: lastBuild != null ? lastBuild() : this.lastBuild,
    photoResults: photoResults ?? this.photoResults,
    busy: busy ?? this.busy,
    message: message != null ? message() : this.message,
    logPath: logPath != null ? logPath() : this.logPath,
  );
}

/// Runs the on-device catalog matching trial (mobile plan item 16).
///
/// Everything here is local and for measurement only: results go to the
/// screen and the JSONL log, never to the backend or the packing flow.
class MatchingLab extends Notifier<LabState> {
  LabEnvironment? _env;
  ImageEncoder? _encoder;
  Future<void> _encoderQueue = Future.value();

  @override
  LabState build() {
    ref.onDispose(() {
      final encoder = _encoder;
      _encoder = null;
      encoder?.close();
    });
    Future.microtask(_load);
    return const LabState();
  }

  Future<LabEnvironment> get _environment async {
    final cached = _env;
    if (cached != null) return cached;
    final LabEnvironment env = await ref.read(labEnvironmentProvider.future);
    _env = env;
    return env;
  }

  Future<void> _load() async {
    try {
      final env = await _environment;
      if (!await env.store.hasReferences()) {
        // First launch: start with the demo catalog.
        await _addDemoProducts(env);
      }
      final refs = await env.store.loadReferences();
      if (!ref.mounted) return;
      state = state.copyWith(references: refs);
      final model =
          await env.models.verified() ??
          await env.models.adoptFrom(env.inbox) ??
          await _installBundledModel(env);
      if (!ref.mounted) return;
      if (model == null) {
        state = state.copyWith(model: ModelStatus.missing);
        return;
      }
      await _openEncoder(model);
      await _buildIfStale();
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(
          model: ModelStatus.failed,
          message: () => 'Could not load the matching lab: $e',
        );
      }
    }
  }

  Future<void> _openEncoder(File model) async {
    final old = _encoder;
    _encoder = null;
    await old?.close();
    final encoder = await ref.read(encoderFactoryProvider)(
      model,
      state.backend,
    );
    if (!ref.mounted) {
      await encoder.close();
      return;
    }
    _encoder = encoder;
    final env = await _environment;
    final index = await env.store.loadIndex(
      merchantKey: kLabMerchantKey,
      encoderId: encoder.id,
      preprocessingVersion: kIndexPreprocessingVersion,
    );
    if (!ref.mounted) return;
    state = state.copyWith(
      model: ModelStatus.ready,
      downloadProgress: () => null,
      encoderId: () => encoder.id,
      index: () => index,
    );
  }

  Future<File?> _installBundledModel(LabEnvironment env) async {
    final bytes = await env.bundledModel?.call();
    return bytes == null ? null : env.models.install(bytes);
  }

  /// Builds the index right away when photos have no vectors yet, so the demo
  /// is ready without a tap.
  Future<void> _buildIfStale() async {
    if (!ref.mounted) return;
    if (state.references.isNotEmpty && !state.indexUpToDate) {
      await buildIndex();
    }
  }

  Future<void> downloadModel() async {
    if (state.model == ModelStatus.downloading) return;
    state = state.copyWith(
      model: ModelStatus.downloading,
      downloadProgress: () => 0,
    );
    try {
      final env = await _environment;
      final file = await env.models.download(
        onProgress: (p) {
          if (ref.mounted) state = state.copyWith(downloadProgress: () => p);
        },
      );
      await _openEncoder(file);
      await _buildIfStale();
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(
          model: ModelStatus.failed,
          downloadProgress: () => null,
          message: () => 'Model download failed: $e',
        );
      }
    }
  }

  Future<void> setBackend(EncoderBackend backend) async {
    if (backend == state.backend || state.busy) return;
    state = state.copyWith(backend: backend, encoderId: () => null);
    final env = await _environment;
    final model = await env.models.verified();
    if (model == null) {
      state = state.copyWith(model: ModelStatus.missing);
      return;
    }
    try {
      await _openEncoder(model);
    } catch (e) {
      state = state.copyWith(
        message: () => '${backend.label} runtime failed to start: $e',
      );
    }
  }

  void clearMessage() => state = state.copyWith(message: () => null);

  // -- References -----------------------------------------------------------

  Future<void> addProduct({
    required String name,
    String? variant,
    required Uint8List photo,
  }) async {
    final env = await _environment;
    final refs = state.references;
    final id = refs.fold(0, (max, p) => p.id > max ? p.id : max) + 1;
    final saved = await env.store.savePhoto(id, photo);
    final product = ReferenceProduct(
      id: id,
      name: name.trim(),
      variant: (variant?.trim().isEmpty ?? true) ? null : variant!.trim(),
      photoFile: saved.fileName,
      photoSha256: saved.sha256,
    );
    await _saveReferences([...refs, product]);
  }

  /// Adds the demo products that are not in the list yet, then indexes them.
  Future<void> loadDemoCatalog() async {
    if (state.busy) return;
    await _addDemoProducts(await _environment);
    if (state.encoderReady) await _buildIfStale();
  }

  Future<void> _addDemoProducts(LabEnvironment env) async {
    final demo = await env.demoCatalog?.call() ?? const [];
    final refs = [...await env.store.loadReferences()];
    final existing = {for (final p in refs) p.label};
    var nextId = refs.fold(0, (max, p) => p.id > max ? p.id : max) + 1;
    for (final d in demo) {
      final product = ReferenceProduct(
        id: nextId,
        name: d.name,
        variant: d.variant,
        photoFile: '',
        photoSha256: '',
      );
      if (existing.contains(product.label)) continue;
      final saved = await env.store.savePhoto(nextId, d.photo);
      refs.add(
        product.copyWith(photoFile: saved.fileName, photoSha256: saved.sha256),
      );
      nextId++;
    }
    await env.store.saveReferences(refs);
    if (ref.mounted) state = state.copyWith(references: refs);
  }

  Future<void> replacePhoto(int productId, Uint8List photo) async {
    final env = await _environment;
    final product = state.references.firstWhere((p) => p.id == productId);
    final saved = await env.store.savePhoto(productId, photo);
    if (saved.fileName != product.photoFile) {
      await env.store.deletePhoto(product.photoFile);
    }
    await _saveReferences([
      for (final p in state.references)
        p.id == productId
            ? p.copyWith(photoFile: saved.fileName, photoSha256: saved.sha256)
            : p,
    ]);
  }

  Future<void> removeProduct(int productId) async {
    final env = await _environment;
    final product = state.references.firstWhere((p) => p.id == productId);
    await env.store.deletePhoto(product.photoFile);
    await _saveReferences([
      for (final p in state.references)
        if (p.id != productId) p,
    ]);
  }

  Future<void> _saveReferences(List<ReferenceProduct> refs) async {
    await (await _environment).store.saveReferences(refs);
    state = state.copyWith(references: refs);
  }

  Future<File> photoFile(ReferenceProduct product) async =>
      (await _environment).store.photo(product.photoFile);

  // -- Index ----------------------------------------------------------------

  /// Encodes new or changed photos and saves the index. On failure the
  /// previous index stays in place.
  Future<void> buildIndex() async {
    final encoder = _encoder;
    if (encoder == null || state.busy) return;
    final env = await _environment;
    state = state.copyWith(
      busy: true,
      building: () =>
          IndexBuildProgress(done: 0, total: state.references.length),
    );
    try {
      final (index, report) = await _exclusive(
        () => syncIndex(
          previous: state.index,
          references: state.references,
          readPhoto: (p) async {
            final f = env.store.photo(p.photoFile);
            return await f.exists() ? f.readAsBytes() : null;
          },
          encoder: encoder,
          merchantKey: kLabMerchantKey,
          onProgress: (p) {
            if (ref.mounted) state = state.copyWith(building: () => p);
          },
        ),
      );
      await env.store.saveIndex(index);
      if (!ref.mounted) return;
      state = state.copyWith(
        index: () => index,
        lastBuild: () => report,
        message: report.skipped.isEmpty
            ? null
            : () =>
                  'Skipped ${report.skipped.length}: '
                  '${report.skipped.values.toSet().join(', ')}',
      );
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(
          message: () => 'Index build failed, kept the previous one: $e',
        );
      }
    } finally {
      if (ref.mounted) {
        state = state.copyWith(busy: false, building: () => null);
      }
    }
  }

  // -- Queries --------------------------------------------------------------

  /// Opens a JSONL log for one test run.
  Future<MatchLog> startLog(String source) async {
    final env = await _environment;
    final log = await MatchLog.start(
      env.store.logs,
      header: {
        'source': source,
        'platform': Platform.operatingSystem,
        'os_version': Platform.operatingSystemVersion,
        'encoder': state.encoderId,
        'backend': state.backend.name,
        'preprocessing': kIndexPreprocessingVersion,
        'merchant': kLabMerchantKey,
        'products': state.index?.productCount,
        'vectors': state.index?.vectorCount,
        'labels': {for (final p in state.references) '${p.id}': p.label},
      },
    );
    state = state.copyWith(logPath: () => log.file.path);
    return log;
  }

  /// Runs every photo through the same crop, encoder and search as live
  /// frames. Use frames exported from recorded packing clips.
  Future<void> testPhotos(List<({String name, Uint8List bytes})> photos) async {
    if (!state.canQuery || state.busy || photos.isEmpty) return;
    state = state.copyWith(busy: true, photoResults: const []);
    final log = await startLog('photos');
    final results = <QueryResult>[];
    try {
      for (final (seq, photo) in photos.indexed) {
        final capturedAt = DateTime.now();
        final result = await _query(
          name: photo.name,
          capturedAt: capturedAt,
          prepare: () => _preparePhoto(photo.bytes),
        );
        results.add(result);
        log.frame(
          seq: seq,
          capturedAt: capturedAt,
          source: 'photo',
          sourceName: photo.name,
          shortlist: result.shortlist,
          labels: state.labels,
          timing: result.timing,
        );
        if (ref.mounted) state = state.copyWith(photoResults: [...results]);
      }
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(message: () => 'Photo test stopped: $e');
      }
    } finally {
      await log.close();
      if (ref.mounted) state = state.copyWith(busy: false);
    }
  }

  /// Shortlist for one camera frame. [capturedAt] is when the frame arrived,
  /// so `timing.total` covers capture to shortlist.
  Future<QueryResult> analyzeFrame(
    FrameBuffer frame, {
    required int rotation,
    required DateTime capturedAt,
    double fraction = kCenterFraction,
  }) => _query(
    name: 'frame',
    capturedAt: capturedAt,
    prepare: () => _prepareFrame(frame, rotation, fraction),
  );

  Future<QueryResult> _query({
    required String name,
    required DateTime capturedAt,
    required Future<(Uint8List, Uint8List)> Function() prepare,
  }) async {
    final encoder = _encoder;
    final index = state.index;
    if (encoder == null || index == null) {
      throw StateError('Download the model and build the index first');
    }
    final t0 = DateTime.now();
    final (rgb, png) = await prepare();
    final t1 = DateTime.now();
    final vector = await _exclusive(() => encoder.encode(toChw(rgb)));
    final t2 = DateTime.now();
    final shortlist = index.search(vector);
    final t3 = DateTime.now();
    double ms(DateTime a, DateTime b) => b.difference(a).inMicroseconds / 1000;
    return QueryResult(
      name: name,
      cropPng: png,
      shortlist: shortlist,
      timing: FrameTiming(
        preprocess: ms(t0, t1),
        encode: ms(t1, t2),
        search: ms(t2, t3),
        total: ms(capturedAt, t3),
      ),
    );
  }

  /// One encoder call at a time: index builds and live queries share it.
  Future<T> _exclusive<T>(Future<T> Function() task) {
    final result = _encoderQueue.then((_) => task());
    _encoderQueue = result.then((_) {}, onError: (_) {});
    return result;
  }
}

// Top-level so the isolate closures capture only their arguments.
Future<(Uint8List, Uint8List)> _preparePhoto(Uint8List bytes) =>
    Isolate.run(() => _withPng(squareView(decodeUpright(bytes))));

Future<(Uint8List, Uint8List)> _prepareFrame(
  FrameBuffer frame,
  int rotation,
  double fraction,
) => Isolate.run(
  () => _withPng(
    squareViewFromFrame(frame, rotation: rotation, fraction: fraction),
  ),
);

(Uint8List, Uint8List) _withPng(Uint8List rgb) =>
    (rgb, img.encodePng(imageFromRgb(rgb), level: 1));

final matchingLabProvider = NotifierProvider<MatchingLab, LabState>(
  MatchingLab.new,
);
