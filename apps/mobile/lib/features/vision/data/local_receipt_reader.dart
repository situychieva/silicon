import 'dart:typed_data';

import '../../packing/domain/engine/order.dart';
import '../../packing/domain/engine/receipt.dart';
import '../domain/receipt_parser.dart';
import 'local_ocr.dart';

/// A clipped or uncertain fragment invalidates the entire receipt.
Future<ReceiptRead> readLocalReceipt({
  required Uint8List jpeg,
  required List<CatalogProduct> catalog,
}) async =>
    parseReceipt(await readTextRows(jpeg, requireComplete: true), catalog);
