import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/router.dart';
import '../application/matching_lab.dart';
import '../data/image_encoder.dart';
import '../data/reference_views.dart';
import '../domain/reference_product.dart';
import 'shortlist_view.dart';

/// Photos are downscaled by the picker; matching works at 640 px anyway.
const _pickMaxSide = 1600.0;

/// Mobile plan item 16: build the MobileCLIP-S0 reference index on the phone
/// and measure local shortlists. Results are logged only and never reach the
/// packing flow.
class MatchingLabScreen extends ConsumerWidget {
  const MatchingLabScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(matchingLabProvider.select((s) => s.message), (_, message) {
      if (message == null) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      ref.read(matchingLabProvider.notifier).clearMessage();
    });
    final state = ref.watch(matchingLabProvider);
    final lab = ref.read(matchingLabProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('On-device matching'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go(Routes.home),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const _Notice(),
          _ModelSection(state: state, lab: lab),
          _ReferencesSection(state: state, lab: lab),
          _IndexSection(state: state, lab: lab),
          _TestSection(state: state, lab: lab),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        'Test only. MobileCLIP-S0 shortlists the whole catalog on this phone. '
        'Results go to the screen and a log file. They never tick a line, '
        'clear an alert or verify an order.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.action});

  final String title;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Card.outlined(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                ?action,
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

// -- Model ------------------------------------------------------------------

class _ModelSection extends StatelessWidget {
  const _ModelSection({required this.state, required this.lab});

  final LabState state;
  final MatchingLab lab;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final status = switch (state.model) {
      ModelStatus.checking => 'Checking…',
      ModelStatus.missing => 'Not downloaded (45.5 MB)',
      ModelStatus.downloading =>
        'Downloading ${((state.downloadProgress ?? 0) * 100).round()}%',
      ModelStatus.ready =>
        state.encoderReady ? 'Ready' : 'Starting ${state.backend.label}…',
      ModelStatus.failed => 'Failed',
    };
    return _Section(
      title: 'Model',
      children: [
        Text(
          'MobileCLIP-S0 image encoder · $status',
          key: const Key('model-status'),
        ),
        if (state.model == ModelStatus.downloading) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: state.downloadProgress),
        ],
        if (state.model == ModelStatus.missing ||
            state.model == ModelStatus.failed) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('download-model'),
            onPressed: lab.downloadModel,
            icon: const Icon(Icons.download),
            label: const Text('Download model'),
          ),
        ],
        if (state.model == ModelStatus.ready) ...[
          const SizedBox(height: 12),
          SegmentedButton<EncoderBackend>(
            segments: [
              for (final b in EncoderBackend.values)
                ButtonSegment(value: b, label: Text(b.label)),
            ],
            selected: {state.backend},
            onSelectionChanged: state.busy
                ? null
                : (s) => lab.setBackend(s.single),
          ),
          const SizedBox(height: 8),
          Text(
            '${state.encoderId ?? '…'}\n$kIndexPreprocessingVersion',
            style: text.bodySmall,
          ),
        ],
      ],
    );
  }
}

// -- References -------------------------------------------------------------

class _ReferencesSection extends StatelessWidget {
  const _ReferencesSection({required this.state, required this.lab});

  final LabState state;
  final MatchingLab lab;

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: 'Packaging photos (${state.references.length})',
      action: TextButton.icon(
        key: const Key('add-product'),
        onPressed: state.busy ? null : () => _addProduct(context),
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      children: [
        if (state.references.isEmpty)
          Text(
            'One clear photo per variant on a plain background, with the '
            'name, size and flavor visible.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        for (final p in state.references)
          _ReferenceTile(
            product: p,
            indexed: state.index?[p.id]?.photoSha256 == p.photoSha256,
            lab: lab,
            enabled: !state.busy,
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('load-demo'),
          onPressed: state.busy ? null : lab.loadDemoCatalog,
          icon: const Icon(Icons.inventory_2_outlined),
          label: const Text('Load demo catalog'),
        ),
      ],
    );
  }

  Future<void> _addProduct(BuildContext context) async {
    final result = await showDialog<_NewProduct>(
      context: context,
      builder: (_) => const _AddProductDialog(),
    );
    if (result == null) return;
    await lab.addProduct(
      name: result.name,
      variant: result.variant,
      photo: result.photo,
    );
  }
}

class _ReferenceTile extends StatelessWidget {
  const _ReferenceTile({
    required this.product,
    required this.indexed,
    required this.lab,
    required this.enabled,
  });

  final ReferenceProduct product;
  final bool indexed;
  final MatchingLab lab;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: FutureBuilder<File>(
        future: lab.photoFile(product),
        builder: (context, snap) => ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox.square(
            dimension: 48,
            child: snap.hasData
                ? Image.file(snap.data!, fit: BoxFit.cover, cacheWidth: 144)
                : const ColoredBox(color: Colors.black12),
          ),
        ),
      ),
      title: Text(product.label),
      subtitle: Text(
        indexed ? '${kReferenceViews.length} vectors' : 'Not indexed',
      ),
      trailing: PopupMenuButton<String>(
        enabled: enabled,
        onSelected: (action) async {
          switch (action) {
            case 'camera' || 'gallery':
              final bytes = await _pickPhoto(
                action == 'camera' ? ImageSource.camera : ImageSource.gallery,
              );
              if (bytes != null) await lab.replacePhoto(product.id, bytes);
            case 'delete':
              await lab.removeProduct(product.id);
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'camera', child: Text('Retake photo')),
          PopupMenuItem(value: 'gallery', child: Text('Choose photo')),
          PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }
}

class _NewProduct {
  const _NewProduct(this.name, this.variant, this.photo);

  final String name;
  final String? variant;
  final Uint8List photo;
}

class _AddProductDialog extends StatefulWidget {
  const _AddProductDialog();

  @override
  State<_AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<_AddProductDialog> {
  final _name = TextEditingController();
  final _variant = TextEditingController();
  Uint8List? _photo;

  @override
  void dispose() {
    _name.dispose();
    _variant.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    final bytes = await _pickPhoto(source);
    if (bytes != null && mounted) setState(() => _photo = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final ready = _name.text.trim().isNotEmpty && _photo != null;
    return AlertDialog(
      title: const Text('Add product'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('product-name'),
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              key: const Key('product-variant'),
              controller: _variant,
              decoration: const InputDecoration(
                labelText: 'Variant (size, flavor)',
              ),
            ),
            const SizedBox(height: 16),
            if (_photo != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(_photo!, height: 160, fit: BoxFit.cover),
              ),
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: () => _pick(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera),
                    label: const Text('Take'),
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: () => _pick(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library),
                    label: const Text('Choose'),
                  ),
                ),
              ],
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
          onPressed: ready
              ? () => Navigator.pop(
                  context,
                  _NewProduct(_name.text, _variant.text, _photo!),
                )
              : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

Future<Uint8List?> _pickPhoto(ImageSource source) async {
  final file = await ImagePicker().pickImage(
    source: source,
    maxWidth: _pickMaxSide,
    maxHeight: _pickMaxSide,
    imageQuality: 92,
  );
  return file?.readAsBytes();
}

// -- Index ------------------------------------------------------------------

class _IndexSection extends StatelessWidget {
  const _IndexSection({required this.state, required this.lab});

  final LabState state;
  final MatchingLab lab;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final index = state.index;
    final building = state.building;
    final report = state.lastBuild;
    return _Section(
      title: 'Reference index',
      children: [
        Text(
          index == null
              ? 'Not built'
              : '${index.productCount} products · ${index.vectorCount} vectors'
                    ' · ${(index.vectorBytes / (1024 * 1024)).toStringAsFixed(2)} MiB',
          key: const Key('index-summary'),
        ),
        if (report != null)
          Text(
            'Last build ${(report.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s'
            ' · encoded ${report.encoded}, reused ${report.kept},'
            ' removed ${report.removed}, skipped ${report.skipped.length}',
            style: text.bodySmall,
          ),
        if (building != null) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: building.total == 0 ? null : building.done / building.total,
          ),
          const SizedBox(height: 4),
          Text(
            '${building.done}/${building.total}'
            '${building.current == null ? '' : ' · ${building.current}'}',
            style: text.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('build-index'),
          onPressed:
              state.encoderReady &&
                  !state.busy &&
                  state.references.isNotEmpty &&
                  !state.indexUpToDate
              ? lab.buildIndex
              : null,
          icon: const Icon(Icons.memory),
          label: Text(state.indexUpToDate ? 'Index up to date' : 'Build index'),
        ),
      ],
    );
  }
}

// -- Tests ------------------------------------------------------------------

class _TestSection extends StatelessWidget {
  const _TestSection({required this.state, required this.lab});

  final LabState state;
  final MatchingLab lab;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = state.canQuery && !state.busy;
    return _Section(
      title: 'Test',
      children: [
        Text(
          'Each image is cropped to its central 60% square, encoded once and '
          'ranked against every product.',
          style: text.bodySmall,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('test-photos'),
                onPressed: enabled ? () => _testPhotos() : null,
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Photos'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                key: const Key('live-camera'),
                onPressed: enabled
                    ? () => context.go(Routes.matchingLive)
                    : null,
                icon: const Icon(Icons.videocam_outlined),
                label: const Text('Live'),
              ),
            ),
          ],
        ),
        if (state.logPath != null) ...[
          const SizedBox(height: 8),
          SelectableText('Log: ${state.logPath}', style: text.bodySmall),
        ],
        for (final r in state.photoResults)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.memory(r.cropPng, width: 72, height: 72),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${r.name} · ${r.timing.encode.round()} ms encode',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall,
                      ),
                      ShortlistView(
                        shortlist: r.shortlist,
                        labels: state.labels,
                        dense: true,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _testPhotos() async {
    final files = await ImagePicker().pickMultiImage(
      maxWidth: _pickMaxSide,
      maxHeight: _pickMaxSide,
      imageQuality: 92,
    );
    if (files.isEmpty) return;
    await lab.testPhotos([
      for (final f in files) (name: f.name, bytes: await f.readAsBytes()),
    ]);
  }
}
