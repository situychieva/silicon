import 'dart:async';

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
import '../../vision/application/vision_providers.dart';
import '../application/providers.dart';
import '../application/session.dart';
import '../data/capture.dart';
import '../data/demo_packing_script.dart';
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
  DateTime? _lastImage, _sample;
  int _count = 0;
  Uint8List? _replayImage;
  bool _playing = false;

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

  void _mode(bool? next) {
    if (_packing == next) return;
    _packing = next;
    _lastImage = null;
    _sample = null;
    _count = 0;
    _camera.setMode(
      packing: next,
      onImage: _image,
      onError: () => _session?.pause('Camera unavailable. Check permissions.'),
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
          _session?.pause('Camera stopped');
        }
      });
    }
    final enabled =
        s != null &&
        s.running &&
        !widget.replay &&
        !_dialog &&
        _foreground &&
        (!s.active || ref.read(apiKeyProvider).hasKey);
    _mode(enabled ? s.active : null);
  }

  void _image(CameraImage image, CameraController camera) async {
    final s = _session!;
    if (!mounted ||
        !s.running ||
        _dialog ||
        _packing != s.active ||
        (s.active && !ref.read(apiKeyProvider).hasKey)) {
      return;
    }
    final now = _lastImage = DateTime.now();
    if (_sample != null && now.difference(_sample!).inMilliseconds < 245) {
      return;
    }
    _sample = now;
    if (!s.active) {
      if (s.reading) return;
      final state = _gate.sample(cameraBuffer(image));
      if (state == PaperState.absent) s.removed();
      if (state == PaperState.steady && s.canScan) {
        unawaited(s.scan(_camera.still));
      }
      return;
    }
    if (_count++ % 2 != 0 || !s.canAnalyze || _encoding) return;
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
        s.pause('Cannot encode camera frames');
      }
    } finally {
      _encoding = false;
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

  Future<void> _replay(PackingSession s) async {
    try {
      final files = await ImagePicker().pickMultiImage(
        requestFullMetadata: false,
      );
      if (!mounted || files.isEmpty || !s.active) return;
      setState(() => _playing = true);
      final token = s.generation;
      for (final file in files) {
        while (mounted && s.generation == token && !s.canAnalyze) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        if (!mounted || s.generation != token) break;
        final jpeg = await compute(_resize, await file.readAsBytes());
        if (!mounted || s.generation != token) break;
        setState(() => _replayImage = jpeg);
        unawaited(s.frame(jpeg, DateTime.now()));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } catch (_) {
      if (mounted) s.pause('Could not read replay photos');
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  static Uint8List _resize(Uint8List bytes) => resizeJpeg(bytes, 960);

  @override
  Widget build(BuildContext context) {
    final s = _session = ref.watch(sessionProvider(widget.replay));
    final hasKey = ref.watch(apiKeyProvider).hasKey;
    final failed = ref.watch(storeProvider).hasError;
    final view = widget.replay
        ? s?.view ?? const ScanView.searching()
        : ref.watch(packingViewProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    final error = failed ? 'Local storage unavailable' : s?.storageError;
    final scanning = !widget.replay && view is ScanView;
    final status =
        error ??
        switch (view) {
          ScanView() when scanning =>
            s?.problem ?? 'Receipt scanner  •  On device',
          _ when !hasKey =>
            'Manual checks  •  Add a Vision key for automatic checks',
          _ when s?.problem != null => s!.problem!,
          _ when widget.replay => 'REPLAY  •  Select frames in order',
          _ when s?.lagMs == null => 'Live  •  OpenAI',
          _ => 'Live  •  OpenAI  •  ${s!.lagMs} ms',
        };
    return Scaffold(
      backgroundColor: PackColors.navy,
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Home',
                  color: Colors.white,
                  onPressed: () {
                    s?.pause('Packing closed');
                    context.go(Routes.home);
                  },
                  icon: const Icon(Icons.close),
                ),
                Expanded(
                  child: Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                if (s != null && s.ready && error == null) ...[
                  if (s.problem != null && (scanning || hasKey))
                    TextButton(
                      onPressed: s.resume,
                      child: const Text(
                        'Retry',
                        style: TextStyle(color: PackColors.scanFrame),
                      ),
                    ),
                  if (widget.replay && s.active && hasKey && s.running)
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
                  if (view is ChecklistView)
                    TextButton(
                      onPressed: s.finish,
                      child: const Text(
                        'Finish',
                        style: TextStyle(color: PackColors.scanFrame),
                      ),
                    ),
                ],
              ],
            ),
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
                              child: ColoredBox(
                                color: PackColors.missing,
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Text(
                                    s.reminder!,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 17,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }
                  return Row(
                    children: [
                      Expanded(flex: 5, child: _preview(guide: true)),
                      Expanded(
                        flex: 4,
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.replay
                                      ? 'Replay order'
                                      : s?.reading == true
                                      ? 'Reading receipt…'
                                      : 'Scan receipt',
                                  style: const TextStyle(
                                    color: PackColors.scanFrame,
                                    fontSize: 28,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  widget.replay
                                      ? 'Enter the order manually, then select recorded frames. Replay does not change saved orders.'
                                      : s?.scanError != null
                                      ? '${s!.scanError}. Remove the receipt and try again.'
                                      : s?.waitForRemoval == true
                                      ? 'Remove the previous receipt'
                                      : s?.reading == true
                                      ? 'Hold still'
                                      : 'Center the order number, items and total inside the guide.',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                  ),
                                ),
                                if (scanning && s != null && s.canScan)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 16),
                                    child: FilledButton(
                                      onPressed: () => s.scan(_camera.still),
                                      child: const Text('Capture now'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _preview({bool guide = false}) {
    if (widget.replay && _replayImage != null) {
      return Image.memory(_replayImage!, gaplessPlayback: true);
    }
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: ValueListenableBuilder(
          valueListenable: _camera.camera,
          builder: (context, c, _) {
            if (c == null) {
              return const Icon(
                Icons.videocam_off_outlined,
                color: Colors.white54,
                size: 40,
              );
            }
            return AspectRatio(
              aspectRatio: c.value.aspectRatio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CameraPreview(c),
                  if (guide)
                    FractionallySizedBox(
                      widthFactor: .32,
                      heightFactor: .8,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: PackColors.scanFrame,
                            width: 2,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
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
