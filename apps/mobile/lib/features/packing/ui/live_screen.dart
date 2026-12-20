import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../app/router.dart';
import '../../../app/theme.dart';
import '../../catalog/catalog.dart';
import '../application/providers.dart';
import '../application/session.dart';
import '../data/capture.dart';
import '../data/package_matcher.dart';
import '../data/packing_store.dart';
import '../domain/engine/order.dart';
import '../domain/packing_view.dart';
import 'checklist_screen.dart';
import 'packing_parts.dart';
import 'status_screen.dart';

class LiveScreen extends ConsumerStatefulWidget {
  const LiveScreen({super.key, this.replay = false});
  final bool replay;
  @override
  ConsumerState<LiveScreen> createState() => _LiveState();
}

class _LiveState extends ConsumerState<LiveScreen> with WidgetsBindingObserver {
  final _camera = PhoneCamera();
  final _gate = ReceiptGate();
  Timer? _tick;
  PackingSession? _session;
  bool _foreground = true, _dialog = false, _encoding = false;
  bool? _packing;
  DateTime? _lastImage, _sample, _lastPackage;
  Uint8List? _replayImage;
  bool _playing = false;

  /// Packing shows the camera full screen with the checklist over it,
  /// rather than side by side.
  bool _fullCamera = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    if (_tick != null) unawaited(WakelockPlus.disable());
    _camera.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => _foreground = true);
      if (_session?.problem == 'Camera interrupted') _session?.resume();
    } else if (_foreground) {
      _foreground = false;
      if (_packing != null || _playing) _session?.pause('Camera interrupted');
      _mode(null);
    }
  }

  /// The screen turned (or is turning): capture follows it so frames and
  /// receipt photos stay upright.
  @override
  void didChangeMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_camera.syncOrientation());
    });
  }

  void _mode(bool? next) {
    if (_packing == next) return;
    _packing = next;
    _lastImage = null;
    _sample = null;
    _lastPackage = null;
    _camera.setMode(
      packing: next,
      onImage: _image,
      onError: () => _session?.pause(
        'Camera unavailable. Allow camera access in Settings, then tap Retry',
      ),
    );
  }

  void _sync() {
    if (!mounted) return;
    final s = _session;
    if (s != null && s.ready && _tick == null) {
      unawaited(WakelockPlus.enable());
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        _session?.tick();
        if (_packing != null &&
            _lastImage != null &&
            DateTime.now().difference(_lastImage!).inSeconds >= 4 &&
            _session?.reading == false) {
          _session?.pause('Camera stopped sending pictures. Tap Retry');
        }
      });
    }
    final enabled =
        s != null && s.running && !widget.replay && !_dialog && _foreground;
    _mode(enabled ? s.active : null);
  }

  void _image(CameraImage image, CameraController camera) async {
    final s = _session!;
    if (!mounted || !s.running || _dialog || _packing != s.active) {
      return;
    }
    final now = _lastImage = DateTime.now();
    // A lid may face the camera for only half a second. The lightweight
    // visual pass can run at 10 Hz while JPEG/OCR stays at 2 Hz.
    if (s.canMatchPackage &&
        (_lastPackage == null ||
            now.difference(_lastPackage!).inMilliseconds >= 98)) {
      _lastPackage = now;
      unawaited(_matchPackage(s, image, now));
    }
    if (_sample != null &&
        now.difference(_sample!).inMilliseconds < (s.active ? 495 : 245)) {
      return;
    }
    _sample = now;
    if (!s.active) {
      if (s.reading) return;
      final state = _gate.sample(cameraBuffer(image));
      if (state == PaperState.absent) s.removed();
      if (state == PaperState.steady && s.canScan) {
        unawaited(s.scan(_receiptPhoto));
      }
      return;
    }
    if (!s.canAnalyze || _encoding) return;
    final token = s.generation;
    _encoding = true;
    try {
      final jpeg = await compute(encodeFrame, (
        cameraBuffer(image),
        rotationFor(camera),
      ));
      if (mounted && token == s.generation && _foreground) {
        unawaited(s.frame(jpeg, now));
      }
    } catch (_) {
      if (mounted && token == s.generation) {
        s.pause('Could not process camera pictures. Tap Retry');
      }
    } finally {
      _encoding = false;
    }
  }

  Future<void> _matchPackage(
    PackingSession session,
    CameraImage image,
    DateTime at,
  ) async {
    final token = session.generation;
    try {
      await session.packageFrame(PackageImage.camera(cameraBuffer(image)), at);
    } catch (_) {
      if (mounted && token == session.generation) {
        session.pause('Could not process camera pictures. Tap Retry');
      }
    }
  }

  Future<void> _manual(PackingSession s) async {
    if (s.catalog.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Add products in Restaurant & menu before starting a manual order.',
          ),
        ),
      );
      return;
    }
    _dialog = true;
    _mode(null);
    final result = await showDialog<(String, Map<int, int>)>(
      context: context,
      builder: (_) => _Manual(products: s.catalog.values.toList()),
    );
    if (!mounted) return;
    if (result != null) await s.manual(result.$1, result.$2);
    if (mounted) setState(() => _dialog = false);
  }

  Future<void> _cancel(PackingSession s, String orderNumber) async {
    _dialog = true;
    _mode(null);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel order $orderNumber?'),
        content: const Text(
          'Packing progress is discarded and the order is not saved to '
          'history. The receipt can be scanned again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep packing'),
          ),
          TextButton(
            key: const Key('confirm-cancel-order'),
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: PackColors.wrong),
            child: const Text('Cancel order'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _dialog = false);
    if (confirmed == true) {
      _fullCamera = false;
      await s.cancel();
    }
  }

  Future<void> _replay(PackingSession s) async {
    try {
      final files = await ImagePicker().pickMultiImage(
        requestFullMetadata: false,
      );
      if (!mounted || files.isEmpty || !s.active) return;
      setState(() => _playing = true);
      final token = s.generation;
      for (final file in files) {
        if (!mounted || s.generation != token || !s.canAnalyze) break;
        final (jpeg, sample) = await compute(_resize, await file.readAsBytes());
        if (!mounted || s.generation != token) break;
        setState(() => _replayImage = jpeg);
        final now = DateTime.now();
        await Future.wait([
          s.packageFrame(sample, now),
          s.frame(jpeg, now),
          Future<void>.delayed(const Duration(milliseconds: 500)),
        ]);
      }
    } catch (_) {
      if (mounted) s.pause('Could not read replay photos');
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  static (Uint8List, PackageImage) _resize(Uint8List bytes) {
    final image = decodeUpright(bytes);
    return (encodeResizedJpeg(image, 960), PackageImage.photo(image));
  }

  Future<Uint8List> _receiptPhoto() async =>
      compute(encodeReceipt, (await _camera.still(), _gate.region));

  @override
  Widget build(BuildContext context) {
    final s = _session = ref.watch(sessionProvider(widget.replay));
    final failed = ref.watch(storeProvider).hasError;
    final announce = ref.watch(announceItemsProvider);
    final view = widget.replay
        ? s?.view ?? const ScanView.searching()
        : ref.watch(packingViewProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    final error = failed ? 'Local storage unavailable' : s?.storageError;
    final status =
        error ??
        switch (view) {
          _ when s?.problem != null => 'Paused',
          _ when widget.replay => 'REPLAY  •  On device',
          ChecklistView() => 'Tap each packed item',
          _ => 'On-device OCR',
        };
    final close = IconButton(
      tooltip: 'Home',
      color: Colors.white,
      onPressed: () {
        s?.pause('Packing closed');
        context.go(Routes.home);
      },
      icon: const Icon(Icons.close),
    );
    final actions = <Widget>[
      if (s != null && s.ready && error == null) ...[
        if (s.problem != null)
          TextButton(
            onPressed: s.resume,
            child: const Text(
              'Retry',
              style: TextStyle(color: PackColors.scanFrame),
            ),
          ),
        if (widget.replay && s.active && s.running && s.checks.isEmpty)
          TextButton(
            onPressed: _playing ? null : () => _replay(s),
            child: Text(
              _playing ? 'Playing…' : 'Select photos',
              style: const TextStyle(color: PackColors.scanFrame),
            ),
          ),
        if (view is ScanView && !s.reading)
          TextButton(
            onPressed: () => _manual(s),
            child: const Text(
              'Manual order',
              style: TextStyle(color: PackColors.scanFrame),
            ),
          ),
        if (view is ChecklistView && announce.hasValue)
          IconButton(
            key: const Key('announce-items'),
            tooltip: announce.value!
                ? 'Stop saying item names'
                : 'Say item names',
            color: Colors.white,
            onPressed: () =>
                ref.read(announceItemsProvider.notifier).set(!announce.value!),
            icon: Icon(
              announce.value! ? Icons.record_voice_over : Icons.voice_over_off,
            ),
          ),
        if (view is ChecklistView && s.checks.isEmpty)
          IconButton(
            key: const Key('toggle-full-camera'),
            tooltip: _fullCamera ? 'Split view' : 'Full camera',
            color: PackColors.scanFrame,
            onPressed: () => setState(() => _fullCamera = !_fullCamera),
            icon: Icon(_fullCamera ? Icons.fullscreen_exit : Icons.fullscreen),
          ),
        if (view is ChecklistView)
          TextButton(
            key: const Key('cancel-order'),
            onPressed: () => _cancel(s, view.orderNumber),
            child: const Text('Cancel', style: TextStyle(color: Colors.white)),
          ),
        if (view is ChecklistView)
          TextButton(
            onPressed: s.finish,
            child: const Text(
              'Finish',
              style: TextStyle(color: PackColors.scanFrame),
            ),
          ),
      ],
    ];
    final scanning =
        error == null && view is! VerifiedView && view is! ChecklistView;
    if (scanning) return _scanScreen(s, close, status, actions);
    // Shown above both the checklist and an open discrepancy card.
    final banner = error == null && view is ChecklistView && s?.problem != null
        ? '${s!.problem!}.'
        : null;
    if (_fullCamera &&
        error == null &&
        view is ChecklistView &&
        s != null &&
        s.checks.isEmpty) {
      return _fullCameraScreen(s, view, close, status, actions, banner);
    }
    final topBar = Row(
      children: [
        close,
        Expanded(
          child: Text(
            status,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white),
          ),
        ),
        ...actions,
      ],
    );
    return Scaffold(
      backgroundColor: PackColors.navy,
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(
          children: [
            topBar,
            if (banner != null) _Banner(banner),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final scale = packScaleFor(box.biggest);
                  if (error != null) {
                    return Center(
                      child: Text(
                        error,
                        style: const TextStyle(color: Colors.white),
                      ),
                    );
                  }
                  if (view is VerifiedView) {
                    return StatusScreen.verified(view, scale: scale);
                  }
                  if (view is ChecklistView && s != null) {
                    final checks = s.checks;
                    if (checks.isNotEmpty) {
                      final urgent = checks.where(
                        (d) =>
                            d.kind == DiscrepancyKind.wrong ||
                            d.kind == DiscrepancyKind.extra,
                      );
                      return _Check(
                        session: s,
                        check: urgent.firstOrNull ?? checks.first,
                      );
                    }
                    final refs = {
                      for (final r in s.references)
                        r.product.id: r.packagingJpeg,
                    };
                    return ChecklistScreen(
                      view: view,
                      scale: scale,
                      onPacked: s.markPacked,
                      photos: {
                        for (final l in s.lines)
                          l.lineId: refs[l.productId] == null
                              ? const Icon(Icons.inventory_2_outlined)
                              : Image.memory(
                                  refs[l.productId]!,
                                  fit: BoxFit.contain,
                                ),
                      },
                      preview: Stack(
                        fit: StackFit.expand,
                        children: [
                          _preview(),
                          if (s.reminder != null)
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: _Reminder(s.reminder!),
                            ),
                        ],
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _preview() {
    if (widget.replay && _replayImage != null) {
      return Image.memory(_replayImage!, gaplessPlayback: true);
    }
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: ValueListenableBuilder(
          valueListenable: _camera.camera,
          builder: (context, c, _) {
            if (c == null) return const _NoCamera();
            return ValueListenableBuilder(
              valueListenable: c,
              builder: (context, value, _) => AspectRatio(
                aspectRatio: shownAspect(value),
                child: CameraPreview(c),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Receipt scanning, laid out like a document scanner: the camera fills
  /// the screen, everything outside the receipt frame is dimmed, the frame's
  /// corners show progress, and the capture button sits on the right.
  Widget _scanScreen(
    PackingSession? s,
    Widget close,
    String status,
    List<Widget> actions,
  ) {
    final reading = s?.reading == true;
    final paused = s?.problem != null;
    final failed = s?.scanError != null || paused;
    final canCapture = !widget.replay && s != null && s.canScan;
    final (title, hint) = paused
        ? ('Paused', '${s!.problem!}.')
        : widget.replay
        ? (
            'Replay order',
            'Enter the order manually, then select recorded frames. Replay does not change saved orders.',
          )
        : reading
        ? ('Reading receipt…', 'Hold still for a moment')
        : failed
        ? (
            "Couldn't use this receipt",
            '${s!.scanError}.\nTake it away and try again, or tap Manual order.',
          )
        : s?.catalog.isEmpty == true
        ? (
            'No products yet',
            'Add products in Restaurant & menu first, so receipt items can be '
                'matched and recognized while packing.',
          )
        : s?.waitForRemoval == true
        ? ('Next receipt', 'Take the previous receipt away')
        : (
            'Scan receipt',
            'Frame the order number, items and total. Hold steady for automatic capture.',
          );
    final frameColor = failed
        ? PackColors.wrong
        : reading
        ? PackColors.scanFrame
        : Colors.white;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: LayoutBuilder(
        builder: (context, box) {
          final screen = box.biggest;
          final pad = MediaQuery.paddingOf(context);
          final portrait = isPortrait(screen);
          final statusRow = _statusRow(close, status);
          final buttons = _buttons(actions);
          final instructions = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: failed
                      ? const Color(0xFFFF8A80)
                      : PackColors.scanFrame,
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                hint,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  height: 1.3,
                ),
              ),
            ],
          );
          final shutter = canCapture
              ? _Shutter(onPressed: () => s.scan(_receiptPhoto))
              : null;
          Widget layout(CameraController? c) {
            final aspect = c == null ? 4 / 3 : shownAspect(c.value);
            // Portrait: controls above and below the frame. Landscape:
            // controls to its left and right.
            final guide = receiptGuide(
              screen,
              aspect,
              area: portrait
                  ? Rect.fromLTRB(
                      0,
                      pad.top + 72,
                      screen.width,
                      screen.height - pad.bottom - 150,
                    )
                  : null,
            );
            _gate.region = guide.inFrame;
            final rect = guide.onScreen;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (widget.replay && _replayImage != null)
                  Image.memory(_replayImage!, gaplessPlayback: true)
                else if (c == null)
                  const _NoCamera()
                else
                  _CoverPreview(c, aspect: aspect),
                if (!widget.replay)
                  CustomPaint(
                    key: const Key('receipt-guide'),
                    painter: _ScanMask(hole: rect, color: frameColor),
                  ),
                if (reading)
                  Positioned.fromRect(
                    rect: rect,
                    child: const Center(
                      child: _Badge(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: PackColors.scanFrame,
                              ),
                            ),
                            SizedBox(width: 10),
                            Text(
                              'Reading…',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (portrait) ...[
                  // Above the frame: close, status and order actions.
                  Positioned(
                    left: pad.left + 8,
                    right: pad.right + 8,
                    top: pad.top + 8,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: statusRow),
                        const SizedBox(width: 8),
                        buttons,
                      ],
                    ),
                  ),
                  // Below the frame: what to do now, and capture.
                  Positioned(
                    left: pad.left + 16,
                    right: pad.right + 16,
                    bottom: pad.bottom + 16,
                    child: Row(
                      key: const Key('scan-panel'),
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(child: instructions),
                        if (shutter != null) ...[
                          const SizedBox(width: 16),
                          shutter,
                        ],
                      ],
                    ),
                  ),
                ] else ...[
                  // Left of the frame: close, status and what to do now.
                  Positioned(
                    left: pad.left + 8,
                    top: pad.top + 8,
                    bottom: pad.bottom + 16,
                    width: math.max(150, rect.left - pad.left - 24),
                    child: Column(
                      key: const Key('scan-panel'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        statusRow,
                        const Spacer(),
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: instructions,
                        ),
                      ],
                    ),
                  ),
                  // Right of the frame: order actions on top, capture in
                  // the middle.
                  Positioned(
                    left: rect.right + 16,
                    right: pad.right + 8,
                    top: pad.top + 8,
                    bottom: pad.bottom + 8,
                    child: Stack(
                      children: [
                        Align(alignment: Alignment.topRight, child: buttons),
                        if (shutter != null) Center(child: shutter),
                      ],
                    ),
                  ),
                ],
              ],
            );
          }

          return ValueListenableBuilder(
            valueListenable: _camera.camera,
            builder: (context, c, _) => c == null
                ? layout(null)
                // Rebuild when capture turns with the screen.
                : ValueListenableBuilder(
                    valueListenable: c,
                    builder: (context, _, _) => layout(c),
                  ),
          );
        },
      ),
    );
  }

  /// Packing with the camera filling the screen: controls on top, the
  /// checklist on a dark card in the bottom corner (along the bottom in
  /// portrait).
  Widget _fullCameraScreen(
    PackingSession s,
    ChecklistView view,
    Widget close,
    String status,
    List<Widget> actions,
    String? banner,
  ) {
    return Scaffold(
      key: const Key('full-camera'),
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: LayoutBuilder(
        builder: (context, box) {
          final screen = box.biggest;
          final pad = MediaQuery.paddingOf(context);
          final portrait = isPortrait(screen);
          final scale = packScaleFor(screen);
          final reminder = s.reminder;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (widget.replay && _replayImage != null)
                Image.memory(
                  _replayImage!,
                  gaplessPlayback: true,
                  fit: BoxFit.cover,
                )
              else
                ValueListenableBuilder(
                  valueListenable: _camera.camera,
                  builder: (context, c, _) => c == null
                      ? const _NoCamera()
                      : ValueListenableBuilder(
                          valueListenable: c,
                          builder: (context, value, _) =>
                              _CoverPreview(c, aspect: shownAspect(value)),
                        ),
                ),
              Positioned(
                left: pad.left + 8,
                right: pad.right + 8,
                top: pad.top + 8,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _statusRow(close, status)),
                    const SizedBox(width: 8),
                    // Give the action pills a width so they can wrap when
                    // Retry or Select photos is present on a narrow phone.
                    Flexible(flex: 2, child: _buttons(actions)),
                  ],
                ),
              ),
              Positioned(
                left: pad.left + 12,
                right: portrait ? pad.right + 12 : null,
                bottom: pad.bottom + 12,
                width: portrait
                    ? null
                    : math.min(380 * scale, screen.width * .45),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (banner != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: _Banner(banner),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (reminder != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: _Reminder(reminder),
                      ),
                      const SizedBox(height: 8),
                    ],
                    ChecklistOverlay(
                      view: view,
                      scale: scale,
                      onPacked: s.markPacked,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Close button and status in dark pills, for controls over the camera.
Widget _statusRow(Widget close, String status) => Row(
  children: [
    _Badge(padding: EdgeInsets.zero, child: close),
    const SizedBox(width: 8),
    Flexible(
      child: _Badge(
        child: Text(
          status,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white),
        ),
      ),
    ),
  ],
);

/// Order actions in dark pills, for controls over the camera.
Widget _buttons(List<Widget> actions) => Wrap(
  alignment: WrapAlignment.end,
  spacing: 8,
  runSpacing: 8,
  children: [
    for (final a in actions)
      _Badge(padding: const EdgeInsets.symmetric(horizontal: 4), child: a),
  ],
);

/// The camera scaled to fill its box, cropping what doesn't fit. [aspect]
/// is the shown width / height.
class _CoverPreview extends StatelessWidget {
  const _CoverPreview(this.camera, {required this.aspect});
  final CameraController camera;
  final double aspect;
  @override
  Widget build(BuildContext context) => ClipRect(
    child: FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: 100 * aspect,
        height: 100,
        child: CameraPreview(camera),
      ),
    ),
  );
}

/// "Add the fries" style reminder on the missing-item color.
class _Reminder extends StatelessWidget {
  const _Reminder(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: PackColors.missing,
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: Text(
        text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
      ),
    ),
  );
}

/// Where to draw the receipt frame on a [screen] showing a camera frame of
/// [aspect] (width / height) scaled to cover it, and the same box as
/// fractions of the frame, for [ReceiptGate]. The frame is centered in
/// [area] (the whole screen by default) and fills 80% of it, keeping the
/// receipt shape of the original 32% × 80% box of a landscape frame. In
/// portrait the shape stays the same, so the frame is width-bound.
@visibleForTesting
({Rect onScreen, Rect inFrame}) receiptGuide(
  Size screen,
  double aspect, {
  Rect? area,
}) {
  final frameH = math.max(screen.height, screen.width / aspect);
  final frameW = frameH * aspect;
  final space = area ?? Offset.zero & screen;
  // Width / height of the receipt frame.
  final shape = .4 * math.max(aspect, 1 / aspect);
  final h = .8 * math.min(space.height, space.width / shape);
  final w = shape * h;
  final onScreen = Rect.fromCenter(center: space.center, width: w, height: h);
  final left = (frameW - screen.width) / 2, top = (frameH - screen.height) / 2;
  return (
    onScreen: onScreen,
    inFrame: Rect.fromLTWH(
      (onScreen.left + left) / frameW,
      (onScreen.top + top) / frameH,
      w / frameW,
      h / frameH,
    ),
  );
}

/// Dims everything but the receipt frame and draws its corners.
class _ScanMask extends CustomPainter {
  const _ScanMask({required this.hole, required this.color});
  final Rect hole;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = RRect.fromRectAndRadius(hole, const Radius.circular(14));
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        Path()..addRRect(frame),
      ),
      Paint()..color = const Color(0x8C000000),
    );
    canvas.drawRRect(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = color.withValues(alpha: .5),
    );
    final corner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = color;
    const arm = 28.0, r = 14.0;
    final l = hole.left, t = hole.top, rt = hole.right, b = hole.bottom;
    for (final path in [
      Path()
        ..moveTo(l, t + arm)
        ..lineTo(l, t + r)
        ..arcToPoint(Offset(l + r, t), radius: const Radius.circular(r))
        ..lineTo(l + arm, t),
      Path()
        ..moveTo(rt - arm, t)
        ..lineTo(rt - r, t)
        ..arcToPoint(Offset(rt, t + r), radius: const Radius.circular(r))
        ..lineTo(rt, t + arm),
      Path()
        ..moveTo(rt, b - arm)
        ..lineTo(rt, b - r)
        ..arcToPoint(Offset(rt - r, b), radius: const Radius.circular(r))
        ..lineTo(rt - arm, b),
      Path()
        ..moveTo(l + arm, b)
        ..lineTo(l + r, b)
        ..arcToPoint(Offset(l, b - r), radius: const Radius.circular(r))
        ..lineTo(l, b - arm),
    ]) {
      canvas.drawPath(path, corner);
    }
  }

  @override
  bool shouldRepaint(_ScanMask old) => old.hole != hole || old.color != color;
}

/// Dark rounded pill that keeps controls readable over the camera.
class _Badge extends StatelessWidget {
  const _Badge({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
  });
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0x99000000),
      borderRadius: BorderRadius.circular(24),
    ),
    child: Padding(padding: padding, child: child),
  );
}

/// Round capture button to the right of the camera, like a camera app.
/// Why packing is not counting, over the camera preview.
class _Banner extends StatelessWidget {
  const _Banner(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: ColoredBox(
      color: PackColors.wrong,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Shutter extends StatelessWidget {
  const _Shutter({required this.onPressed});
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Semantics(
        button: true,
        label: 'Capture now',
        child: InkResponse(
          key: const Key('capture-now'),
          onTap: onPressed,
          radius: 40,
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 4),
            ),
            padding: const EdgeInsets.all(5),
            child: const DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: PackColors.scanFrame,
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      const Text(
        'Capture',
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

class _NoCamera extends StatelessWidget {
  const _NoCamera();
  @override
  Widget build(BuildContext context) => const Center(
    child: Icon(Icons.videocam_off_outlined, color: Colors.white54, size: 40),
  );
}

class _Check extends StatelessWidget {
  const _Check({required this.session, required this.check});
  final PackingSession session;
  final Discrepancy check;
  @override
  Widget build(BuildContext context) {
    final d = check;
    final red =
        d.kind == DiscrepancyKind.wrong || d.kind == DiscrepancyKind.extra;
    final gap = d.kind == DiscrepancyKind.visibilityGap;
    final missing = d.kind == DiscrepancyKind.missing;
    final unknown = d.kind == DiscrepancyKind.unknown;
    return ColoredBox(
      color: red ? PackColors.wrong : PackColors.missing,
      child: ListView(
        key: ValueKey(d.id),
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 18),
        children: [
          Text(
            switch (d.kind) {
              DiscrepancyKind.wrong => 'WRONG ITEM',
              DiscrepancyKind.extra => 'EXTRA ITEM',
              DiscrepancyKind.missing => 'MISSING ITEM',
              DiscrepancyKind.visibilityGap => 'CHECK THE BAG',
              DiscrepancyKind.unknown => 'CHECK THE ITEM',
            },
            style: TextStyle(
              color: red ? Colors.white : Colors.black,
              fontWeight: FontWeight.bold,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            d.message,
            style: TextStyle(
              color: red ? Colors.white : Colors.black,
              fontSize: 26,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 16),
          if (unknown || missing)
            for (final l in session.lines.where(
              (l) => !l.complete && (unknown || l.lineId == d.lineId),
            ))
              Card(
                child: ListTile(
                  title: Text(l.label),
                  subtitle: Text('${l.remaining} remaining'),
                  trailing: const Icon(Icons.add_task),
                  onTap: () => session.correct(d.id, lineId: l.lineId),
                ),
              ),
          FilledButton(
            onPressed: () => session.correct(d.id),
            child: Text(
              gap
                  ? 'I checked the bag'
                  : red
                  ? 'Removed from bag'
                  : missing
                  ? 'Keep packing'
                  : 'Nothing added',
            ),
          ),
        ],
      ),
    );
  }
}

class _Manual extends StatefulWidget {
  const _Manual({required this.products});
  final List<CatalogProduct> products;
  @override
  State<_Manual> createState() => _ManualState();
}

class _ManualState extends State<_Manual> {
  String number = '';
  final counts = <int, int>{};
  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.all(8),
    contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
    content: SizedBox(
      width: 500,
      height: 300,
      child: ListView(
        children: [
          TextField(
            decoration: const InputDecoration(labelText: 'Order number'),
            onChanged: (v) => setState(() => number = v.trim()),
          ),
          for (final p in widget.products)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(p.label),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    onPressed: (counts[p.id] ?? 0) == 0
                        ? null
                        : () =>
                              setState(() => counts[p.id] = counts[p.id]! - 1),
                    icon: const Icon(Icons.remove),
                  ),
                  Text('${counts[p.id] ?? 0}'),
                  IconButton(
                    onPressed: () =>
                        setState(() => counts[p.id] = (counts[p.id] ?? 0) + 1),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: number.isEmpty || !counts.values.any((q) => q > 0)
            ? null
            : () => Navigator.pop(context, (number, counts)),
        child: const Text('Start order'),
      ),
    ],
  );
}
