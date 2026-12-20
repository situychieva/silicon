import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart';

typedef ProductDraft = ({String name, List<PackagePhoto> photos});

class AddProductDialog extends StatefulWidget {
  const AddProductDialog({
    super.key,
    required this.pickPhoto,
    required this.imageFor,
    this.cropExisting,
    this.product,
  });

  final Future<PackagePhoto?> Function(ImageSource) pickPhoto;
  final ImageProvider Function(PackagePhoto) imageFor;
  final Future<PackagePhoto> Function(PackagePhoto)? cropExisting;
  final Product? product;

  @override
  State<AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<AddProductDialog> {
  static const _limit = 3;
  late final _photos = [...?widget.product?.photos];
  late String _name = widget.product?.name ?? '';
  int _selected = 0;
  bool _picking = false;
  String? _error;

  Future<void> _pick(ImageSource? source) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      if (source == null) {
        _photos[_selected] = await widget.cropExisting!(_photos[_selected]);
      } else {
        final photo = await widget.pickPhoto(source);
        if (photo == null) return;
        _photos.add(photo);
        _selected = _photos.length - 1;
      }
    } on PlatformException {
      _error = 'Could not open the camera or gallery. Check permissions and try again.';
    } on FormatException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Could not read this photo. Try a different one.';
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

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
          fit: BoxFit.cover,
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
        (product != null || (_name.isNotEmpty && _photos.isNotEmpty));
    return AlertDialog(
      title: Text(product == null ? 'Add product' : 'Packaging photos'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (product == null)
            TextField(
              key: const Key('product-name'),
              decoration: const InputDecoration(labelText: 'Product name'),
              textCapitalization: TextCapitalization.sentences,
              onChanged: (value) => setState(() => _name = value.trim()),
            )
          else
            Text(
              [product.name, ?product.variant].join(' '),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          const SizedBox(height: 16),
          if (current == null)
            const Text(
              'Show one label or lid against a plain background. The app will crop it for you.',
            )
          else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image(
                image: ResizeImage(widget.imageFor(current), width: 384),
                width: 144,
                height: 144,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Text('Photo unavailable'),
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_photos.length == 1)
                  const Text('1 of $_limit photos')
                else
                  for (var i = 0; i < _photos.length; i++) _thumbnail(i),
                IconButton(
                  tooltip: 'Remove photo',
                  onPressed: _picking ? null : _remove,
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            if (widget.cropExisting != null && current.original == current.crop)
              TextButton.icon(
                onPressed: _picking ? null : () => _pick(null),
                icon: const Icon(Icons.crop),
                label: const Text('Auto-crop'),
              )
            else if (_photos.length > _limit)
              const Text(
                'You can keep these photos. To add a new one, reduce the set to two.',
              )
            else
              Text(
                _photos.length == _limit
                    ? 'Check all $_limit photos. Remove one to replace it.'
                    : 'Check the crop. You can add another angle.',
              ),
          ],
          if (_picking) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (_photos.length < _limit)
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                TextButton.icon(
                  onPressed: _picking ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera),
                  label: const Text('Take'),
                ),
                TextButton.icon(
                  onPressed: _picking ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library),
                  label: const Text('Choose'),
                ),
              ],
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: canApply
              ? () => Navigator.pop(context, (name: _name, photos: _photos))
              : null,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
