import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../packing/data/capture.dart';
import 'catalog.dart';
import 'rotation.dart';

/// The guide is for framing only. Only the model can propose a crop.
class PackageCamera extends StatefulWidget {
  const PackageCamera({super.key, required this.register, this.stageFrame});

  final Future<PackagePhoto> Function(File) register;
  final Future<File> Function(Uint8List)? stageFrame;

  @override
  State<PackageCamera> createState() => _PackageCameraState();
}

class _PackageCameraState extends State<PackageCamera>
    with WidgetsBindingObserver {
  final _camera = PhoneCamera();
  bool _busy = false;
  bool _unavailable = false;
  String? _error;
  int? _samples;
  Completer<void>? _interrupted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  void _open() {
    _camera.setMode(
      resolution: ResolutionPreset.veryHigh,
      onError: () {
        if (mounted) setState(() => _unavailable = true);
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => _unavailable = false);
      _open();
    } else if (state == AppLifecycleState.inactive) {
      _interrupt();
      _camera.setMode(resolution: null, onError: () {});
    }
  }

  @override
  void didChangeMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_camera.syncOrientation());
    });
  }

  void _interrupt() {
    _interrupted?.complete();
    _interrupted = null;
  }

  @override
  void dispose() {
    _interrupt();
    WidgetsBinding.instance.removeObserver(this);
    _camera.dispose();
    super.dispose();
  }

  Future<RotationFrame?> _encode(
    CameraImage image,
    CameraController camera,
  ) async {
    try {
      return await compute(rotationFrame, (
        cameraBuffer(image),
        rotationFor(camera),
      ));
    } catch (error) {
      debugPrint('Could not encode rotation frame: $error');
      return null;
    }
  }

  Future<List<PackagePhoto>> _rotate(CameraController camera) async {
    final frames = <Future<RotationFrame?>>[];
    final sampler = RotationSampler();
    final clock = Stopwatch();
    bool active() => mounted && _camera.camera.value == camera;
    setState(() => _samples = 0);
    final interrupted = _interrupted = Completer<void>();
    await camera.startImageStream((image) {
      if (!active() || !clock.isRunning || !sampler.accept(clock.elapsed)) {
        return;
      }
      frames.add(_encode(image, camera));
      setState(() => _samples = frames.length);
    });
    clock.start();
    await interrupted.future.timeout(rotationDuration, onTimeout: () {});
    _interrupted = null;
    clock.stop();
    if (!active()) return [];
    setState(() => _samples = null);
    await camera.stopImageStream();
    final candidates = (await Future.wait(frames))
        .whereType<RotationFrame>()
        .toList();
    final selected = suggestAngles(candidates);
    final photos = <PackagePhoto>[];
    for (final i in selected) {
      if (!mounted) return [];
      final file = await widget.stageFrame!(candidates[i].jpeg);
      photos.add(await widget.register(file));
    }
    return photos;
  }

  Future<void> _pick({bool gallery = false, bool rotate = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (rotate) {
        final photos = await _rotate(_camera.camera.value!);
        if (photos.isEmpty) {
          _error = 'No photos captured. Try another rotation.';
        } else if (mounted && ModalRoute.of(context)!.isCurrent) {
          Navigator.pop(context, photos);
        }
        return;
      }
      final file = gallery
          ? await ImagePicker().pickImage(
              source: ImageSource.gallery,
              requestFullMetadata: false,
            )
          : await _camera.camera.value!.takePicture();
      if (file == null || !mounted) return;
      final photo = await widget.register(File(file.path));
      if (mounted && ModalRoute.of(context)!.isCurrent) {
        Navigator.pop(context, [photo]);
      }
    } catch (_) {
      _error = rotate
          ? 'Could not capture the rotation. Try again.'
          : 'Could not read this photo. Try again or choose another.';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _samples = null;
        });
      }
    }
  }

  String get _hint {
    if (_error != null) return _error!;
    if (_samples != null) {
      return 'Turn slowly · $_samples of $rotationSamples photos';
    }
    if (_busy) return 'Preparing photos…';
    if (_unavailable) return 'Choose a photo from your gallery.';
    return widget.stageFrame == null
        ? 'Center one label or lid. Keep size and flavor visible.'
        : 'Center one package. Take a photo or rotate once for three views.';
  }

  Widget _preview(CameraController? camera) {
    if (_unavailable) {
      return const Text(
        'Allow camera access in Settings to take photos.',
        style: TextStyle(color: Colors.white),
        textAlign: TextAlign.center,
      );
    }
    if (camera == null) {
      return const CircularProgressIndicator(color: Colors.white);
    }
    return CameraPreview(
      camera,
      child: LayoutBuilder(
        builder: (_, size) {
          final side = .76 * math.min(size.maxWidth, size.maxHeight);
          return Center(
            child: Container(
              width: side,
              height: side,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: PackColors.scanFrame, width: 2),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: PackColors.ink,
    appBar: AppBar(
      foregroundColor: Colors.white,
      backgroundColor: PackColors.ink,
      title: const Text('Packaging photo'),
      centerTitle: true,
      leading: const CloseButton(),
    ),
    body: SafeArea(
      child: ValueListenableBuilder(
        valueListenable: _camera.camera,
        builder: (context, camera, _) => Column(
          children: [
            Expanded(child: Center(child: _preview(camera))),
            if (_busy)
              LinearProgressIndicator(
                value: _samples == null ? null : _samples! / rotationSamples,
              ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                _hint,
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextButton.icon(
                      onPressed: _busy ? null : () => _pick(gallery: true),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Gallery'),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Take photo',
                    icon: const Icon(Icons.radio_button_checked),
                    color: Colors.white,
                    disabledColor: Colors.white38,
                    iconSize: 64,
                    onPressed: _busy || camera == null || _unavailable
                        ? null
                        : _pick,
                  ),
                  if (widget.stageFrame != null)
                    Expanded(
                      child: TextButton.icon(
                        onPressed: _busy || camera == null || _unavailable
                            ? null
                            : () => _pick(rotate: true),
                        icon: const Icon(Icons.threesixty),
                        label: const Text('Rotate 5s'),
                        style: TextButton.styleFrom(
                          foregroundColor: PackColors.scanFrame,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
