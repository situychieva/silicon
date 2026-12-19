import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:packcheck/features/packing/domain/engine/order.dart';
import 'package:packcheck/features/packing/domain/engine/receipt.dart';
import 'package:packcheck/features/vision/data/openai_vision_client.dart';
import 'package:packcheck/features/vision/domain/vision_client.dart';

const _key = 'sk-test-0123456789abcdefghijklmnop';

/// Records requests and answers with a scripted status and body.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.status, this.body, {this.headers = const {}});

  int status;
  String body;
  Map<String, List<String>> headers;
  DioExceptionType? fail;
  final requests = <RequestOptions>[];
  final bodies = <Map<String, Object?>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (requestStream != null) {
      final bytes = await requestStream.expand((c) => c).toList();
      bodies.add(jsonDecode(utf8.decode(bytes)) as Map<String, Object?>);
    }
    if (fail != null) {
      throw DioException(
        requestOptions: options,
        type: fail!,
        message: 'boom $_key',
      );
    }
    return ResponseBody.fromString(body, status, headers: headers);
  }

  @override
  void close({bool force = false}) {}
}

String responseWith(Object output, {Map<String, Object?>? usage}) =>
    jsonEncode({
      'status': 'completed',
      'output': [
        {'type': 'reasoning', 'summary': []},
        {
          'type': 'message',
          'content': [
            {'type': 'output_text', 'text': jsonEncode(output)},
          ],
        },
      ],
      'usage': ?usage,
    });

final jpeg = Uint8List.fromList([0xff, 0xd8, 1, 2, 3]);
const cola = CatalogProduct(id: 7, name: 'Coca-Cola', variant: '0.5 L');
const fries = CatalogProduct(id: 5, name: 'Fries', variant: 'Medium');
final refs = [
  CatalogReference(product: cola, packagingJpeg: jpeg),
  const CatalogReference(product: fries),
];

void main() {
  late FakeAdapter adapter;
  String? key;
  var rejectedCalls = 0;

  OpenAiVisionClient client() => OpenAiVisionClient(
    readKey: () => key,
    onKeyRejected: () => rejectedCalls++,
    adapter: adapter,
  );

  setUp(() {
    key = _key;
    rejectedCalls = 0;
    adapter = FakeAdapter(
      200,
      responseWith(
        {
          'items_in_hands': [7, 7],
          'unknown_item_in_hands': false,
          'hand_over_bag': true,
          'bag_visible': true,
          'view_blocked': false,
        },
        usage: {
          'input_tokens': 1200,
          'input_tokens_details': {'cached_tokens': 1024},
          'output_tokens': 30,
        },
      ),
    );
  });

  group('frame request', () {
    test('posts to the fixed URL with the plan settings', () async {
      final result = await client().observeFrame(jpeg: jpeg, references: refs);

      final r = adapter.requests.single;
      expect(r.uri, kOpenAiResponsesUrl);
      expect(r.method, 'POST');
      expect(r.headers['Authorization'], 'Bearer $_key');
      expect(r.followRedirects, isFalse);
      expect(r.maxRedirects, 0);

      final body = adapter.bodies.single;
      expect(body['model'], 'gpt-6.1-terra');
      expect(body['reasoning'], {'effort': 'none'});
      expect(body['store'], false);
      expect(body['service_tier'], 'default');
      expect(body['prompt_cache_key'], startsWith('packcheck-frame-'));
      final format = (body['text'] as Map)['format'] as Map;
      expect(format['type'], 'json_schema');
      expect(format['strict'], true);

      final input = body['input'] as List;
      final developer = (input[0] as Map)['content'] as List;
      final user = (input[1] as Map)['content'] as List;
      // Reference photo before the live frame, both at low detail.
      expect(
        developer.where((c) => (c as Map)['type'] == 'input_image'),
        hasLength(1),
      );
      expect(user.single, containsPair('detail', 'low'));
      expect(
        (user.single as Map)['image_url'],
        startsWith('data:image/jpeg;base64,'),
      );
      // The extracted order is never sent with frames.
      expect(jsonEncode(body), isNot(contains('order')));

      expect(result.value.itemsInHands, [7, 7]);
      expect(result.value.handOverBag, isTrue);
      expect(result.usage.inputTokens, 1200);
      expect(result.usage.cachedInputTokens, 1024);
      expect(result.usage.outputTokens, 30);
    });

    test('rejects product ids outside the catalog', () async {
      adapter.body = responseWith({
        'items_in_hands': [99],
        'unknown_item_in_hands': false,
        'hand_over_bag': false,
        'bag_visible': true,
        'view_blocked': false,
      });
      await expectLater(
        client().observeFrame(jpeg: jpeg, references: refs),
        throwsA(
          isA<VisionFailure>().having(
            (f) => f.kind,
            'kind',
            VisionFailureKind.invalidOutput,
          ),
        ),
      );
    });

    test('a refusal or malformed output is a typed failure', () async {
      adapter.body = jsonEncode({
        'status': 'completed',
        'output': [
          {
            'type': 'message',
            'content': [
              {'type': 'refusal', 'refusal': 'no'},
            ],
          },
        ],
      });
      await expectLater(
        client().observeFrame(jpeg: jpeg, references: refs),
        throwsA(
          isA<VisionFailure>().having(
            (f) => f.kind,
            'kind',
            VisionFailureKind.refused,
          ),
        ),
      );
      adapter.body = '{not json';
      await expectLater(
        client().observeFrame(jpeg: jpeg, references: refs),
        throwsA(
          isA<VisionFailure>().having(
            (f) => f.kind,
            'kind',
            VisionFailureKind.invalidOutput,
          ),
        ),
      );
    });
  });

  group('key safety', () {
    test('no key: no request is made', () async {
      key = null;
      await expectLater(
        client().observeFrame(jpeg: jpeg, references: refs),
        throwsA(
          isA<VisionFailure>().having((f) => f.needsKey, 'needsKey', isTrue),
        ),
      );
      expect(adapter.requests, isEmpty);
    });

    test('401 and 403 report a rejected key', () async {
      for (final status in [401, 403]) {
        adapter
          ..status = status
          ..body = '{"error":{"message":"Incorrect API key provided: $_key"}}';
        try {
          await client().observeFrame(jpeg: jpeg, references: refs);
          fail('expected a failure');
        } on VisionFailure catch (f) {
          expect(f.kind, VisionFailureKind.rejectedKey);
          expect(f.toString(), isNot(contains('sk-')));
        }
      }
      expect(rejectedCalls, 2);
    });

    test('redirects are not followed', () async {
      adapter
        ..status = 307
        ..body = ''
        ..headers = {
          'location': ['https://evil.example/steal'],
        };
      await expectLater(
        client().observeFrame(jpeg: jpeg, references: refs),
        throwsA(
          isA<VisionFailure>().having(
            (f) => f.kind,
            'kind',
            VisionFailureKind.server,
          ),
        ),
      );
      expect(adapter.requests, hasLength(1));
    });

    test('statuses and transport errors map without leaking details', () async {
      final cases = {
        429: VisionFailureKind.rateLimited,
        504: VisionFailureKind.timeout,
        500: VisionFailureKind.server,
      };
      for (final MapEntry(key: status, value: kind) in cases.entries) {
        adapter.status = status;
        await expectLater(
          client().observeFrame(jpeg: jpeg, references: refs),
          throwsA(isA<VisionFailure>().having((f) => f.kind, 'kind', kind)),
        );
      }
      adapter.fail = DioExceptionType.receiveTimeout;
      await expectLater(
        client().observeFrame(jpeg: jpeg, references: refs),
        throwsA(
          isA<VisionFailure>()
              .having((f) => f.kind, 'kind', VisionFailureKind.timeout)
              .having((f) => f.toString(), 'text', isNot(contains('sk-'))),
        ),
      );
      adapter.fail = DioExceptionType.connectionError;
      await expectLater(
        client().observeFrame(jpeg: jpeg, references: refs),
        throwsA(
          isA<VisionFailure>().having(
            (f) => f.kind,
            'kind',
            VisionFailureKind.network,
          ),
        ),
      );
      expect(rejectedCalls, 0);
    });
  });

  group('on-device receipts', () {
    const channel = MethodChannel('packcheck/receipt_ocr');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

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

    test(
      'without a key, rejoins columns in print order without HTTP',
      () async {
        key = null;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'recognize');
          expect(call.arguments, jpeg);
          return [
            box('#1044', .1),
            box('Fries Medium', .2),
            box('Fanta Orange 0.5 L', .3),
            box('Items: 3', .4),
            box('1', .31, left: .7),
            box('2', .19, left: .7),
          ];
        });
        final result = await client().readReceipt(
          jpeg: jpeg,
          catalog: [cola, fries],
        );
        expect(adapter.requests, isEmpty);
        expect(result.usage.inputTokens, 0);
        expect(result.usage.outputTokens, 0);
        final read = result.value;
        expect(read.orderNumber, '1044');
        expect(read.wholeReceiptVisible, isTrue);
        expect(read.lines.map((l) => l.match), [
          ReceiptLineMatch.catalog,
          ReceiptLineMatch.offCatalog,
        ]);
        expect(read.lines.map((l) => l.quantity), [2, 1]);
        expect(read.lines.first.productId, 5);
        expect(read.lines.last.productId, isNull);
      },
    );

    test(
      'tolerates noise outside the invoice but requires every item',
      () async {
        final rows = [
          box('***', .05, confidence: .3),
          box('Заказ Nº 141', .15),
          box('Customer', .22, confidence: .3),
          box('Наименование', .3),
          box('K-во Цена Сумма', .3, left: .5),
          box('Fries Medium', .4),
          box('1 порц х', .47),
          box('0 0', .47, left: .6),
          box('Количество блюд:', .55),
          box('1', .55, left: .6),
          box('***', .7, confidence: .3),
        ];
        messenger.setMockMethodCallHandler(channel, (_) async => rows);
        Future<ReceiptRead> read() async =>
            (await client().readReceipt(jpeg: jpeg, catalog: [fries])).value;
        final result = await read();
        expect(result.orderNumber, '141');
        expect(result.lines.single.productId, fries.id);
        expect(result.lines.single.quantity, 1);

        for (final index in [1, 3, 5, 6, 9]) {
          rows[index]['confidence'] = .3;
          expect((await read()).problem, contains('blurry'));
          rows[index]['confidence'] = .95;
        }
        rows.add(box('Burger', .36, left: 0));
        expect((await read()).problem, contains('touches the edge'));
        expect(adapter.requests, isEmpty);
      },
    );

    test(
      'never skips a clipped or low-confidence row, even with a key',
      () async {
        for (final uncertain in [
          box('1 x Burger', .3, confidence: .2),
          box('1 x Burger', .3, left: 0),
        ]) {
          messenger.setMockMethodCallHandler(
            channel,
            (_) async => [
              box('#1044', .1),
              box('2 x Fries Medium', .2),
              uncertain,
              box('Total 12.00', .4),
            ],
          );
          final result = await client().readReceipt(
            jpeg: jpeg,
            catalog: [fries],
          );
          expect(result.value.wholeReceiptVisible, isFalse);
        }
        expect(adapter.requests, isEmpty);
      },
    );

    test('platform failures are sanitized without a cloud fallback', () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(
          code: 'recognition',
          message: 'private receipt',
        );
      });
      await expectLater(
        client().readReceipt(jpeg: jpeg, catalog: [cola]),
        throwsA(isA<VisionFailure>()),
      );
      expect(adapter.requests, isEmpty);
    });
  });

  test('label: two high-detail views', () async {
    adapter.body = responseWith({
      'views': [
        {
          'label_text': 'Fanta Orange 500 ml',
          'name': 'Fanta Orange',
          'variant': '500 ml',
        },
        {'label_text': null, 'name': 'Fanta Orange', 'variant': null},
      ],
      'same_single_item': true,
    });
    final read = (await client().readLabel(first: jpeg, second: jpeg)).value;
    final user =
        ((adapter.bodies.single['input'] as List)[1] as Map)['content'] as List;
    expect(user, hasLength(2));
    expect(user.every((c) => (c as Map)['detail'] == 'high'), isTrue);
    expect(read.first.variant, '500 ml');
    expect(read.second.variant, isNull);
    expect(read.sameSingleItem, isTrue);
  });
}
