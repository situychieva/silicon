import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object> box(
  String text,
  double top, {
  double left = .2,
  double confidence = .95,
}) => {
  'text': text,
  'confidence': confidence,
  'top': top,
  'bottom': top + .05,
  'left': left,
  'right': left + .2,
};

List<Map<String, Object>> boxes(List<String> rows) => [
  for (final (i, row) in rows.indexed) box(row, .1 + .1 * i),
];

void mockOcr(Future<Object?> Function(Uint8List jpeg) recognize) {
  const channel = MethodChannel('packcheck/text_ocr');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    expect(call.method, 'recognize');
    return recognize(call.arguments as Uint8List);
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}
