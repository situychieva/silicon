import 'dart:async';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../app/router.dart';
import '../application/matching_lab.dart';
import '../data/match_log.dart';
import '../data/preprocessing.dart';
import '../domain/run_stats.dart';
import 'shortlist_view.dart';

/// Two analyzed frames per second, as planned for the packing stream.
const _analysisInterval = Duration(milliseconds: 500);

/// Battery level is logged this often during a run.
const _batteryInterval = Duration(minutes: 1);

/// Live camera test, landscape like packing mode. Analyzes the central square
/// of the frame twice a second and logs every shortlist.
class LiveMatchingScreen extends ConsumerStatefulWidget {
  const LiveMatchingScreen({super.key});

  @override
  ConsumerState<LiveMatchingScreen> createState() => _LiveMatchingScreenState();
}

class _LiveMatchingScreenState extends ConsumerState<LiveMatchingScreen>
    with WidgetsBindingObserver {
  CameraController? _camera;
  MatchLog? _log;
  Timer? _batteryTimer;
  String? _error;

  final _stats = RunStats();
  QueryResult? _last;
  int _frameSeq = 0;
  DateTime? _lastDue;
  bool _analyzing = false;
  bool _paused = false;
  int? _rotationOverride;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    _batteryTimer?.cancel();
    _stopCamera();
    _log?.event('end', _summary());
    _log?.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Stop in the background, as the packing stream does.
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _log?.event('background');
      _stopCamera();
    } else if (state == AppLifecycleState.resumed && _camera == null) {
      _log?.event('foreground');
      _startCamera();
    }
  }

  Future<void> _start() async {
    try {
      _log = await ref.read(matchingLabProvider.notifier).startLog('camera');
      _batteryTimer = Timer.periodic(_batteryInterval, (_) => _logBattery());
      unawaited(_logBattery());
      await _startCamera();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _logBattery() async {
    try {
      _log?.event('battery', {'level': await Battery().batteryLevel});
    } on PlatformException {
      // Not available on simulators.
    }
  }

  Future<void> _startCamera() async {
    final cameras = await availableCameras();
    if (cameras.isEmpty) {
      if (mounted) setState(() => _error = 'No camera on this device');
      return;
    }
    final back = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    final camera = CameraController(
      back,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: Platform.isIOS
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.yuv420,
    );
    await camera.initialize();
    if (!mounted) {
      await camera.dispose();
      return;
    }
    _log?.event('camera', {
      'lens': back.name,
      'sensor_orientation': back.sensorOrientation,
      'preview': '${camera.value.previewSize}',
    });
    await camera.startImageStream(_onFrame);
    setState(() => _camera = camera);
  }

  void _stopCamera() {
    final camera = _camera;
    _camera = null;
    if (camera == null) return;
    if (camera.value.isStreamingImages) {
      camera.stopImageStream().whenComplete(camera.dispose);
    } else {
      camera.dispose();
    }
  }

  /// Clockwise turn that makes the buffer upright for the current device
  /// orientation. The rotate button overrides it if a device reports
  /// otherwise; the crop preview shows what the encoder sees.
  int get _autoRotation {
    final camera = _camera;
    if (camera == null) return 0;
    final device = switch (camera.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final sensor = camera.description.sensorOrientation;
    return camera.description.lensDirection == CameraLensDirection.front
        ? (sensor + device) % 360
        : (sensor - device + 360) % 360;
  }

  int get _rotation => _rotationOverride ?? _autoRotation;

  void _onFrame(CameraImage image) {
    _frameSeq++;
    if (_paused) return;
    final now = DateTime.now();
    final last = _lastDue;
    if (last != null && now.difference(last) < _analysisInterval) return;
    _lastDue = now;
    if (_analyzing) {
      // The previous frame is still running: this analysis slot is lost.
      _stats.dropped++;
      return;
    }
    _analyzing = true;
    final seq = _frameSeq;
    // The plugin reuses its buffers, so copy before going async.
    final frame = FrameBuffer(
      width: image.width,
      height: image.height,
      format: image.format.group == ImageFormatGroup.bgra8888
          ? FrameFormat.bgra8888
          : FrameFormat.yuv420,
      planes: [
        for (final p in image.planes)
          FramePlane(
            bytes: Uint8List.fromList(p.bytes),
            bytesPerRow: p.bytesPerRow,
            bytesPerPixel: p.bytesPerPixel,
          ),
      ],
    );
    unawaited(_analyze(frame, seq, now));
  }

  Future<void> _analyze(FrameBuffer frame, int seq, DateTime capturedAt) async {
    final lab = ref.read(matchingLabProvider.notifier);
    try {
      final result = await lab.analyzeFrame(
        frame,
        rotation: _rotation,
        capturedAt: capturedAt,
      );
      _stats.addLatency(result.timing.total);
      _log?.frame(
        seq: seq,
        capturedAt: capturedAt,
        source: 'camera',
        shortlist: result.shortlist,
        labels: ref.read(matchingLabProvider).labels,
        timing: result.timing,
      );
      if (mounted) setState(() => _last = result);
    } catch (e) {
      _log?.event('error', {'seq': seq, 'message': '$e'});
      if (mounted) setState(() => _error = '$e');
    } finally {
      _analyzing = false;
    }
  }

  Map<String, Object?> _summary() => {
    'analyzed': _stats.analyzed,
    'dropped': _stats.dropped,
    'camera_frames': _frameSeq,
    'median_ms': _stats.medianMs,
    'p95_ms': _stats.p95Ms,
    'analyzed_per_s': _stats.analyzedPerSecond(DateTime.now()),
  };

  void _rotate() {
    setState(() => _rotationOverride = (_rotation + 90) % 360);
    _log?.event('rotation', {'degrees': _rotationOverride});
  }

  void _togglePause() {
    setState(() => _paused = !_paused);
    _log?.event(_paused ? 'pause' : 'resume');
  }

  @override
  Widget build(BuildContext context) {
    final labels = ref.watch(matchingLabProvider.select((s) => s.labels));
    final camera = _camera;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Center(
                child: camera == null || !camera.value.isInitialized
                    ? Text(
                        _error ?? 'Starting camera…',
                        style: const TextStyle(color: Colors.white70),
                      )
                    : AspectRatio(
                        aspectRatio: camera.value.aspectRatio,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CameraPreview(camera),
                            const _CropFrame(fraction: kCenterFraction),
                          ],
                        ),
                      ),
              ),
            ),
            SizedBox(
              width: 300,
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: _Panel(
                  result: _last,
                  labels: labels,
                  stats: _stats,
                  rotation: _rotation,
                  paused: _paused,
                  error: _error,
                  onRotate: _rotate,
                  onPause: _togglePause,
                  onClose: () => context.go(Routes.matchingLab),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Outlines the square that is cropped and encoded.
class _CropFrame extends StatelessWidget {
  const _CropFrame({required this.fraction});

  final double fraction;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final side =
            fraction *
            (box.maxWidth < box.maxHeight ? box.maxWidth : box.maxHeight);
        return Center(
          child: Container(
            width: side,
            height: side,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white, width: 2),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        );
      },
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.result,
    required this.labels,
    required this.stats,
    required this.rotation,
    required this.paused,
    required this.error,
    required this.onRotate,
    required this.onPause,
    required this.onClose,
  });

  final QueryResult? result;
  final Map<int, String> labels;
  final RunStats stats;
  final int rotation;
  final bool paused;
  final String? error;
  final VoidCallback onRotate;
  final VoidCallback onPause;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final result = this.result;
    String ms(double? v) => v == null ? '–' : '${v.round()} ms';
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox.square(
                  dimension: 88,
                  child: result == null
                      ? const ColoredBox(color: Colors.black12)
                      : Image.memory(result.cropPng, gaplessPlayback: true),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DefaultTextStyle(
                  style: text.labelSmall!,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Analyzed ${stats.analyzed} · dropped ${stats.dropped}',
                      ),
                      Text(
                        '${stats.analyzedPerSecond(DateTime.now()).toStringAsFixed(1)} /s',
                      ),
                      Text(
                        'Median ${ms(stats.medianMs)} · p95 ${ms(stats.p95Ms)}',
                      ),
                      if (result != null)
                        Text(
                          'Prep ${ms(result.timing.preprocess)} · '
                          'encode ${ms(result.timing.encode)}',
                        ),
                      Text('Rotation $rotation°'),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: SingleChildScrollView(
              child: result == null
                  ? Text(
                      error ?? 'Hold an item inside the square',
                      style: text.bodySmall,
                    )
                  : ShortlistView(shortlist: result.shortlist, labels: labels),
            ),
          ),
          Row(
            children: [
              IconButton(
                tooltip: 'Rotate crop',
                onPressed: onRotate,
                icon: const Icon(Icons.rotate_90_degrees_cw),
              ),
              IconButton(
                tooltip: paused ? 'Resume' : 'Pause',
                onPressed: onPause,
                icon: Icon(paused ? Icons.play_arrow : Icons.pause),
              ),
              const Spacer(),
              TextButton(onPressed: onClose, child: const Text('Done')),
            ],
          ),
        ],
      ),
    );
  }
}
