import 'dart:typed_data';

import '../../packing/domain/engine/order.dart';
import '../../packing/domain/engine/receipt.dart';
import '../domain/receipt_parser.dart';
import 'local_ocr.dart';

/// Preserve uncertain rows so the parser can reject unreadable order items.
Future<ReceiptRead> readLocalReceipt({
  required Uint8List jpeg,
  required List<CatalogProduct> catalog,
}) async => parseReceiptRows(await recognizeText(jpeg, receipt: true), catalog);
