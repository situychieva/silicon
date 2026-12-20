import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../packing/application/providers.dart';
import '../packing/data/packing_store.dart';
import '../vision/data/local_ocr.dart';
import 'add_product_dialog.dart';
import 'catalog.dart';
import 'local_menu_reader.dart';
import 'package_camera.dart';
import 'package_registration.dart';
import 'rotation.dart';

class CatalogScreen extends ConsumerStatefulWidget {
  const CatalogScreen({super.key});
  @override
  ConsumerState<CatalogScreen> createState() => _CatalogState();
}

class _CatalogState extends ConsumerState<CatalogScreen> {
  final _name = TextEditingController();
  final _picker = ImagePicker();
  final _pages = <Uint8List>[];
  final _items = <Product>[];
  final _pending = <PackagePhoto, PendingPhoto>{};
  Future<Directory>? _rotationCache;
  PackingStore? _store;
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _run(() async {
      final store = await ref.read(storeProvider.future);
      final name = await store.merchant();
      final items = await store.products();
      if (!mounted) return;
      _name.text = name;
      _items.addAll(items);
      _store = store;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    final cache = _rotationCache;
    if (cache != null) unawaited(_clearCache(cache));
    super.dispose();
  }

  Future<void> _clearCache(Future<Directory> cache) async {
    try {
      await (await cache).delete(recursive: true);
    } on FileSystemException {
      // Temporary camera data may already have been reclaimed.
    }
  }

  Future<File> _stageFrame(Uint8List data) async {
    final cache = await (_rotationCache ??= Directory.systemTemp.createTemp(
      'angles-',
    ));
    return File('${cache.path}/${DateTime.now().microsecondsSinceEpoch}.jpg')
        .writeAsBytes(data);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on OcrFailure {
      _error =
          'Could not read the menu on this device. Your pages are still here.';
    } on FormatException catch (e) {
      _error = e.message;
    } on StateError {
      _error = 'Finish the active order before changing the catalog.';
    } catch (_) {
      _error = 'Could not complete this action. Please try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static Uint8List _page(Uint8List data) => resizeJpeg(data, 2000);
  Future<void> _pick({int? replace, bool gallery = false}) => _run(() async {
    final files = gallery
        ? await _picker.pickMultiImage(
            maxWidth: 2000,
            maxHeight: 2000,
            imageQuality: 92,
            requestFullMetadata: false,
          )
        : [
            ?await _picker.pickImage(
              source: ImageSource.camera,
              maxWidth: 2000,
              maxHeight: 2000,
              imageQuality: 92,
            ),
          ];
    for (final file in files) {
      final jpeg = await compute(_page, await file.readAsBytes());
      if (replace != null) {
        _pages[replace] = jpeg;
      } else {
        _pages.add(jpeg);
      }
    }
  });

  Future<void> _import() => _run(() async {
    final drafts = await readLocalMenu(_pages);
    mergeMenu(_items, drafts);
    _pages.clear();
  });

  Future<void> _save() => _run(() async {
    if (_items.any((p) => p.review != null)) {
      throw const FormatException('Review flagged products before saving.');
    }
    if (_items.map((p) => p.key).toSet().length != _items.length) {
      throw const FormatException(
        'Remove duplicate names with the same variant.',
      );
    }
    final index = ref.read(mobileClipIndexProvider);
    await _store!.saveCatalog(_name.text, _items, pending: _pending);
    unawaited(
      index?.cachePhotos(_store!, [for (final p in _pending.keys) p.crop]),
    );
    if (mounted) Navigator.pop(context);
  });

  Future<void> _package([Product? product]) async {
    final picked = <PackagePhoto, PendingPhoto>{};
    Future<PackagePhoto> register(File original) async {
      final crop = await registerPackagePhoto(await original.readAsBytes());
      final id = DateTime.now().microsecondsSinceEpoch;
      final path = 'package-$id.jpg';
      final photo = (
        original: path,
        crop: crop == null ? path : 'crop-$id.jpg',
      );
      picked[photo] = (original: original, crop: crop);
      return photo;
    }

    Future<List<PackagePhoto>?> capture({bool rotation = false}) =>
        Navigator.of(context).push<List<PackagePhoto>>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => PackageCamera(
              register: register,
              stageFrame: rotation ? _stageFrame : null,
            ),
          ),
        );

    final first = product == null ? await capture(rotation: true) : null;
    if (!mounted || (product == null && first == null)) return;
    final result = await showDialog<ProductDraft>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AddProductDialog(
        product: product,
        firstPhotos: first ?? const [],
        pickPhoto: () async => (await capture())?.single,
        cropExisting: (photo) async {
          final source = picked[photo] ?? _pending[photo];
          final file =
              source?.original ??
              File('${_store!.root.path}/${photo.original}');
          final next = await register(file);
          return next.original == next.crop ? photo : next;
        },
        useOriginal: (photo) {
          final full = (original: photo.original, crop: photo.original);
          final source = picked[photo] ?? _pending[photo];
          if (source != null) {
            picked[full] = (original: source.original, crop: null);
          }
          return full;
        },
        imageFor: (photo) => _imageFor(photo, picked[photo]),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (product == null) {
        _items.add(Product(name: result.name, photos: result.photos));
      } else {
        product.photos = result.photos;
      }
      _pending.addAll(picked);
      _prunePhotos();
    });
  }

  void _prunePhotos() {
    final used = _items.expand((item) => item.photos).toSet();
    _pending.removeWhere((photo, _) => !used.contains(photo));
  }

  Future<void> _edit(Product item) async {
    final edited = await showDialog<Product>(
      context: context,
      builder: (_) => _Editor(item),
    );
    if (!mounted || edited == null) return;
    setState(() => _items[_items.indexOf(item)] = edited);
  }

  ImageProvider _imageFor(PackagePhoto photo, [PendingPhoto? draft]) {
    final pending = draft ?? _pending[photo];
    if (pending != null) {
      final crop = pending.crop;
      return crop == null ? FileImage(pending.original) : MemoryImage(crop);
    }
    return FileImage(File('${_store!.root.path}/${photo.crop}'));
  }

  Widget _thumb(Product p) {
    if (p.photos.isEmpty) return const Icon(Icons.add_a_photo_outlined);
    final provider = _imageFor(p.photos.first);
    return Image(
      image: ResizeImage(provider, width: 120),
      width: 44,
      height: 44,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<Product>>{};
    for (final p in _items) {
      (groups[p.category ?? 'Other'] ??= []).add(p);
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Restaurant & menu'),
        actions: [
          TextButton(
            onPressed: _busy || _store == null ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: AbsorbPointer(
              absorbing: _busy,
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                children: [
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(
                      labelText: 'Restaurant name (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    'Import menu',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Text(
                    'Use one product per line. Review each scanned product before saving.',
                  ),
                  Wrap(
                    spacing: 10,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _pick(gallery: true),
                        icon: const Icon(Icons.photo_outlined),
                        label: const Text('Gallery'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _pick(),
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: const Text('Camera'),
                      ),
                    ],
                  ),
                  if (_pages.isNotEmpty) ...[
                    SizedBox(
                      height: 140,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _pages.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (_, i) => Column(
                          children: [
                            Image.memory(
                              _pages[i],
                              width: 105,
                              height: 88,
                              fit: BoxFit.cover,
                            ),
                            Row(
                              children: [
                                IconButton(
                                  tooltip: 'Retake',
                                  onPressed: () => _pick(replace: i),
                                  icon: const Icon(Icons.refresh),
                                ),
                                IconButton(
                                  tooltip: 'Remove page',
                                  onPressed: () =>
                                      setState(() => _pages.removeAt(i)),
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: _busy ? null : _import,
                      child: Text(_busy ? 'Processing…' : 'Read on device'),
                    ),
                  ],
                  const Divider(height: 32),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Review inventory',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _package,
                        icon: const Icon(Icons.add),
                        label: const Text('Add'),
                      ),
                    ],
                  ),
                  Text(
                    _items.isEmpty
                        ? 'Add your first product with a name and a clear packaging photo.'
                        : 'Tap a product to edit it. Tap its camera or photo to add up to $maxPackagePhotos packaging photos.',
                  ),
                  for (final group in groups.entries) ...[
                    if (groups.length > 1 || group.key != 'Other')
                      Padding(
                        padding: const EdgeInsets.only(top: 16, bottom: 4),
                        child: Text(
                          group.key,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    for (final p in group.value)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        onTap: () => _edit(p),
                        leading: IconButton(
                          onPressed: () => _package(p),
                          tooltip: 'Manage packaging photos',
                          icon: _thumb(p),
                        ),
                        title: Text([p.name, ?p.variant].join(' ')),
                        subtitle: Text(
                          [
                            if (p.price != null) '${p.price}',
                            ?p.review,
                            if (p.photos.isEmpty) 'No packaging photo',
                            if (p.photos.length > 1 && p.review == null)
                              '${p.photos.length} photos',
                          ].join(' · '),
                          style: p.review == null
                              ? null
                              : TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                        ),
                        trailing: IconButton(
                          tooltip: 'Remove product',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => setState(() {
                            _items.remove(p);
                            _prunePhotos();
                          }),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor(this.product);
  final Product product;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  final _form = GlobalKey<FormState>();
  late final draft = Product.fromRow(
    widget.product.toRow(),
    photos: widget.product.photos,
  );
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Review product'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.product.review != null) Text(widget.product.review!),
          TextFormField(
            initialValue: draft.name,
            decoration: const InputDecoration(labelText: 'Product name'),
            validator: (v) => v!.trim().isEmpty ? 'Name required' : null,
            onChanged: (v) => draft.name = v.trim(),
          ),
          TextFormField(
            initialValue: draft.variant,
            decoration: const InputDecoration(labelText: 'Variant or size'),
            onChanged: (v) =>
                draft.variant = v.trim().isEmpty ? null : v.trim(),
          ),
          TextFormField(
            initialValue: draft.category,
            decoration: const InputDecoration(labelText: 'Category'),
            onChanged: (v) =>
                draft.category = v.trim().isEmpty ? null : v.trim(),
          ),
          TextFormField(
            initialValue: draft.price?.toString(),
            decoration: const InputDecoration(labelText: 'Price'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) =>
                v!.isEmpty ||
                    draft.price != null &&
                        draft.price!.isFinite &&
                        draft.price! >= 0
                ? null
                : 'Check price',
            onChanged: (v) =>
                draft.price = num.tryParse(v.replaceAll(',', '.')),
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
        onPressed: () {
          if (_form.currentState!.validate()) Navigator.pop(context, draft);
        },
        child: const Text('Apply'),
      ),
    ],
  );
}

final _history = FutureProvider.autoDispose(
  (ref) async => (await ref.watch(storeProvider.future)).orders(active: false),
);

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Verified orders')),
    body: ref
        .watch(_history)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) =>
              const Center(child: Text('Could not open order history')),
          data: (orders) => orders.isEmpty
              ? const Center(child: Text('No verified orders yet'))
              : ListView.builder(
                  itemCount: orders.length,
                  itemBuilder: (context, i) {
                    final saved = orders[i], order = saved.snapshot;
                    return ExpansionTile(
                      leading: const Icon(Icons.check_circle_outline),
                      title: Text(
                        'Order #${order.orderNumber}  ·  ${order.totalUnits} ${order.totalUnits == 1 ? 'item' : 'items'}',
                      ),
                      subtitle: Text(saved.updated.toString().split('.').first),
                      children: [
                        for (final l in order.lines)
                          ListTile(
                            title: Text(l.label),
                            trailing: Text('${l.packed}/${l.expected}'),
                          ),
                      ],
                    );
                  },
                ),
        ),
  );
}
