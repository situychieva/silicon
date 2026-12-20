import 'package:material_ui/material_ui.dart';

import '../domain/engine/order.dart';

class ManualOrderDialog extends StatefulWidget {
  const ManualOrderDialog({super.key, required this.products});
  final List<CatalogProduct> products;

  @override
  State<ManualOrderDialog> createState() => _ManualOrderDialogState();
}

class _ManualOrderDialogState extends State<ManualOrderDialog> {
  final _number = TextEditingController();
  final _counts = <int, int>{};

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _change(int id, int delta) {
    setState(() {
      final count = (_counts[id] ?? 0) + delta;
      if (count > 0) {
        _counts[id] = count;
      } else {
        _counts.remove(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final total = _counts.values.fold(0, (sum, count) => sum + count);
    return ValueListenableBuilder(
      valueListenable: _number,
      builder: (context, value, products) {
        final number = value.text.trim();
        final hint = switch ((number.isEmpty, total == 0)) {
          (true, true) => 'Enter an order number and tap + to add an item.',
          (true, false) => 'Enter an order number.',
          (false, true) => 'Tap + to add an item.',
          (false, false) => null,
        };
        return AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.all(8),
          contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          content: SizedBox(
            width: 500,
            height: 260,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _number,
                  decoration: const InputDecoration(labelText: 'Order number'),
                ),
                Expanded(child: products!),
                Text(
                  hint ?? (total == 1 ? '1 item' : '$total items'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: hint == null
                  ? () => Navigator.pop(context, (number, _counts))
                  : null,
              child: const Text('Start order'),
            ),
          ],
        );
      },
      child: ListView.builder(
        itemCount: widget.products.length,
        itemBuilder: (context, index) {
          final product = widget.products[index];
          final count = _counts[product.id] ?? 0;
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(product.label),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  onPressed: count == 0 ? null : () => _change(product.id, -1),
                  icon: const Icon(Icons.remove),
                ),
                Text('$count'),
                IconButton(
                  onPressed: () => _change(product.id, 1),
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
