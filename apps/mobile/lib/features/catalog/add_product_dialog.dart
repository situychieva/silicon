import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'rotation.dart';

typedef ProductDraft = ({String name, List<PackagePhoto> photos});

class AddProductDialog extends StatefulWidget {
  const AddProductDialog({
    super.key,
    required this.pickPhoto,
    required this.imageFor,
    this.firstPhotos = const [],
    this.useOriginal,
    this.cropExisting,
    this.product,
  });

  final List<PackagePhoto> firstPhotos;
  final PackagePhoto Function(PackagePhoto)? useOriginal;
  final Future<PackagePhoto?> Function() pickPhoto;
  final ImageProvider Function(PackagePhoto) imageFor;
  final Future<PackagePhoto> Function(PackagePhoto)? cropExisting;
  final Product? product;

  @override
  State<AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<AddProductDialog> {
  late final _photos = [...?widget.product?.photos, ...widget.firstPhotos];
  final _cropped = <PackagePhoto, PackagePhoto>{};
  final _name = TextEditingController();
  int _selected = 0;
  bool _picking = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick({bool replace = false, bool crop = false}) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final photo = crop
          ? await widget.cropExisting!(_photos[_selected])
          : await widget.pickPhoto();
      if (photo == null || !mounted) return;
      if (crop || replace) {
        _photos[_selected] = photo;
      } else {
        _photos.add(photo);
        _selected = _photos.length - 1;
      }
    } catch (_) {
      _error = 'Could not read this photo. Try a different one.';
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _toggle(PackagePhoto current) => setState(() {
    _error = null;
    if (_cropped.containsKey(current)) {
      _photos[_selected] = _cropped[current]!;
    } else {
      final full = widget.useOriginal!(current);
      _cropped[full] = current;
      _photos[_selected] = full;
    }
  });

  void _remove() => setState(() {
    _photos.removeAt(_selected);
    if (_selected > 0) _selected--;
    _error = null;
  });

  Widget _thumbnail(int i) => IconButton(
    tooltip: 'View photo ${i + 1}',
    onPressed: _picking ? null : () => setState(() => _selected = i),
    isSelected: i == _selected,
    icon: Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          width: 2,
          color: i == _selected
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Image(
          image: ResizeImage(widget.imageFor(_photos[i]), width: 96),
          width: 32,
          height: 32,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final current = _photos.isEmpty ? null : _photos[_selected];
    final canApply =
        !_picking &&
        (product != null ||
            (_name.text.trim().isNotEmpty && _photos.isNotEmpty));
    final full = current?.original == current?.crop;
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          leading: const CloseButton(),
          title: Text(product == null ? 'Add product' : 'Packaging photos'),
          centerTitle: true,
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                children: [
                  if (product != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(
                        [product.name, ?product.variant].join(' '),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  if (current == null)
                    const Text(
                      'Show one label or lid against a plain background.',
                      textAlign: TextAlign.center,
                    )
                  else ...[
                    SizedBox(
                      height: (MediaQuery.sizeOf(context).height * .34).clamp(
                        160,
                        320,
                      ),
                      child: Image(
                        image: ResizeImage(
                          widget.imageFor(current),
                          width: 720,
                          allowUpscaling: false,
                        ),
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) =>
                            const Center(child: Text('Photo unavailable')),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      full ? 'Using original photo' : 'Auto-cropped photo',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        TextButton.icon(
                          onPressed: _picking
                              ? null
                              : () => _pick(replace: true),
                          icon: const Icon(Icons.photo_camera_outlined),
                          label: const Text('Retake'),
                        ),
                        if (_cropped.containsKey(current) ||
                            (!full && widget.useOriginal != null))
                          TextButton.icon(
                            onPressed: _picking ? null : () => _toggle(current),
                            icon: Icon(full ? Icons.crop : Icons.open_in_full),
                            label: Text(full ? 'Use crop' : 'Use original'),
                          )
                        else if (full &&
                            product != null &&
                            widget.cropExisting != null)
                          TextButton.icon(
                            onPressed: _picking
                                ? null
                                : () => _pick(crop: true),
                            icon: const Icon(Icons.crop),
                            label: const Text('Auto-crop'),
                          ),
                      ],
                    ),
                  ],
                  if (_picking) const LinearProgressIndicator(),
                  if (_error != null)
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (product == null) ...[
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('product-name'),
                      controller: _name,
                      decoration: const InputDecoration(
                        labelText: 'Product name',
                        hintText: 'Include size and flavor as on the receipt',
                        border: OutlineInputBorder(),
                      ),
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_photos.length > 1)
                        for (var i = 0; i < _photos.length; i++) _thumbnail(i),
                      if (_photos.length < maxPackagePhotos)
                        TextButton.icon(
                          onPressed: _picking ? null : _pick,
                          icon: const Icon(Icons.add),
                          label: Text(
                            current == null ? 'Add photo' : 'Add angle',
                          ),
                        ),
                      if (current != null &&
                          (product != null || _photos.length > 1))
                        IconButton(
                          tooltip: 'Remove photo',
                          onPressed: _picking ? null : _remove,
                          icon: const Icon(Icons.delete_outline),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: canApply
                        ? () => Navigator.pop(context, (
                            name: product?.name ?? _name.text.trim(),
                            photos: _photos,
                          ))
                        : null,
                    child: Text(product == null ? 'Add to inventory' : 'Apply'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
