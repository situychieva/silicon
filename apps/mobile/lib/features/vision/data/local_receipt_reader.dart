import 'dart:typed_data';

import '../../packing/domain/engine/order.dart';
import '../../packing/domain/engine/receipt.dart';
import '../domain/receipt_parser.dart';
import 'local_ocr.dart';

/// Keep uncertain rows in place so the parser can skip broken item pairs.
Future<ReceiptRead> readLocalReceipt({
  required Uint8List jpeg,
  required List<CatalogProduct> catalog,
}) async => parseReceiptRows(await recognizeText(jpeg, receipt: true), catalog);
