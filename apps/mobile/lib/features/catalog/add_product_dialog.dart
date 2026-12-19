import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

typedef NewProduct = ({String name, XFile photo});

class AddProductDialog extends StatefulWidget {
  const AddProductDialog({
    super.key,
    required this.pickPhoto,
    required this.actionLabel,
  });

  final Future<XFile?> Function(ImageSource) pickPhoto;
  final String actionLabel;

  @override
  State<AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<AddProductDialog> {
  String _name = '';
  XFile? _photo;
  bool _picking = false;
  String? _error;

  Future<void> _pick(ImageSource source) async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await widget.pickPhoto(source);
      if (file != null) _photo = file;
    } on PlatformException {
      _error = 'Could not open the camera or gallery. Check permissions and try again.';
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = _photo;
    return AlertDialog(
      title: const Text('Add product'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('product-name'),
            decoration: const InputDecoration(labelText: 'Product name'),
            textCapitalization: TextCapitalization.sentences,
            onChanged: (value) => setState(() => _name = value.trim()),
          ),
          const SizedBox(height: 16),
          if (photo != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                File(photo.path),
                height: 160,
                cacheHeight: 480,
              ),
            )
          else
            const Text(
              'Center the label or lid in a close-up packaging photo.',
            ),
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
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _name.isEmpty || photo == null || _picking
              ? null
              : () => Navigator.pop(context, (name: _name, photo: photo)),
          child: Text(widget.actionLabel),
        ),
      ],
    );
  }
}
