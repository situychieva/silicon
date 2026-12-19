import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../packing/domain/engine/order.dart';
import '../../packing/domain/engine/receipt.dart';
import '../domain/vision_client.dart';

/// The only URL the direct client ever calls. `API_BASE_URL` is ignored.
final kOpenAiResponsesUrl = Uri.parse('https://api.openai.com/v1/responses');

/// Model settings from README §6 "Model settings for the regular frame
/// stream" and §7. Starting values; the AI owner tunes them.
class OpenAiVisionSettings {
  const OpenAiVisionSettings({
    this.model = 'gpt-6.1-terra',
    this.frameReasoning = 'none',
    this.frameDetail = 'low',
    this.referenceDetail = 'low',
    this.receiptReasoning = 'low',
    this.receiptDetail = 'original',
    this.labelReasoning = 'low',
    this.labelDetail = 'high',
    this.menuReasoning = 'low',
    this.menuDetail = 'high',
    this.serviceTier = 'default',
    this.timeout = const Duration(seconds: 20),
  });

  final String model;
  final String frameReasoning;
  final String frameDetail;
  final String referenceDetail;
  final String receiptReasoning;
  final String receiptDetail;
  final String labelReasoning;
  final String labelDetail;
  final String menuReasoning;
  final String menuDetail;
  final String serviceTier;
  final Duration timeout;
}

/// v0 direct client for the private demo phone. Calls the OpenAI Responses
/// API with a key that lives only in memory ([readKey]).
///
/// Never logs or rethrows headers, image bodies or raw errors: failures are
/// [VisionFailure] categories with at most an HTTP status.
class OpenAiVisionClient implements VisionClient {
  OpenAiVisionClient({
    required this.readKey,
    this.onKeyRejected,
    this.settings = const OpenAiVisionSettings(),
    HttpClientAdapter? adapter,
  }) : _dio = Dio(
         BaseOptions(
           connectTimeout: settings.timeout,
           sendTimeout: settings.timeout,
           receiveTimeout: settings.timeout,
           followRedirects: false,
           maxRedirects: 0,
           responseType: ResponseType.plain,
           validateStatus: (_) => true,
         ),
       ) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  /// Reads the memory-only key at call time.
  final String? Function() readKey;

  /// Called on 401/403 so the holder can drop the key.
  final void Function()? onKeyRejected;
  final OpenAiVisionSettings settings;
  final Dio _dio;

  // -- Operations -----------------------------------------------------------

  @override
  Future<VisionResult<FrameReport>> observeFrame({
    required Uint8List jpeg,
    required List<CatalogReference> references,
  }) async {
    final ids = {for (final r in references) r.product.id};
    // Instructions and reference photos first, in a fixed order, so the
    // prefix can be cached; the live frame last.
    final developer = <Map<String, Object?>>[
      _text(_framePrompt),
      for (final r in references) ...[
        _text('Product ${r.product.id}: ${r.product.label}'),
        if (r.packagingJpeg != null)
          _image(r.packagingJpeg!, settings.referenceDetail),
      ],
    ];
    final (json, usage) = await _call(
      name: 'frame_observation',
      schema: _frameSchema,
      reasoning: settings.frameReasoning,
      cacheKey: 'packcheck-frame-${_catalogKey(references)}',
      developer: developer,
      user: [_image(jpeg, settings.frameDetail)],
    );
    final items = _list(json, 'items_in_hands').map((e) => e as int).toList();
    if (items.any((id) => !ids.contains(id))) {
      throw const VisionFailure(VisionFailureKind.invalidOutput);
    }
    return VisionResult(
      FrameReport(
        itemsInHands: items,
        unknownItemInHands: _bool(json, 'unknown_item_in_hands'),
        handOverBag: _bool(json, 'hand_over_bag'),
        bagVisible: _bool(json, 'bag_visible'),
        viewBlocked: _bool(json, 'view_blocked'),
      ),
      usage,
    );
  }

  @override
  Future<VisionResult<ReceiptRead>> readReceipt({
    required Uint8List jpeg,
    required List<CatalogProduct> catalog,
  }) async {
    final catalogText = [
      for (final p in catalog)
        '${p.id}: ${p.name}${p.variant == null ? '' : ' | ${p.variant}'}',
    ].join('\n');
    final (json, usage) = await _call(
      name: 'receipt_read',
      schema: _receiptSchema,
      reasoning: settings.receiptReasoning,
      developer: [
        _text('$_receiptPrompt\n\nCatalog (id: name | variant):\n$catalogText'),
      ],
      user: [_image(jpeg, settings.receiptDetail)],
    );
    final lines = <ReceiptLine>[];
    for (final raw in _list(json, 'lines')) {
      final l = raw as Map<String, Object?>;
      final match = switch (l['match']) {
        'catalog' => ReceiptLineMatch.catalog,
        'off_catalog' => ReceiptLineMatch.offCatalog,
        'ambiguous' => ReceiptLineMatch.ambiguous,
        'unreadable' => ReceiptLineMatch.unreadable,
        _ => throw const VisionFailure(VisionFailureKind.invalidOutput),
      };
      lines.add(
        ReceiptLine(
          printedName: (l['printed_name'] as String?) ?? '',
          variant: l['variant'] as String?,
          quantity: l['quantity'] as int?,
          match: match,
          productId: l['product_id'] as int?,
        ),
      );
    }
    return VisionResult(
      ReceiptRead(
        orderNumber: json['order_number'] as String?,
        wholeReceiptVisible: _bool(json, 'whole_receipt_visible'),
        lines: lines,
      ),
      usage,
    );
  }

  @override
  Future<VisionResult<LabelRead>> readLabel({
    required Uint8List first,
    required Uint8List second,
  }) async {
    final (json, usage) = await _call(
      name: 'label_read',
      schema: _labelSchema,
      reasoning: settings.labelReasoning,
      developer: [_text(_labelPrompt)],
      user: [
        _image(first, settings.labelDetail),
        _image(second, settings.labelDetail),
      ],
    );
    final views = _list(json, 'views').cast<Map<String, Object?>>();
    if (views.length != 2) {
      throw const VisionFailure(VisionFailureKind.invalidOutput);
    }
    LabelView view(Map<String, Object?> v) => LabelView(
      labelText: v['label_text'] as String?,
      name: v['name'] as String?,
      variant: v['variant'] as String?,
    );
    return VisionResult(
      LabelRead(
        first: view(views[0]),
        second: view(views[1]),
        sameSingleItem: _bool(json, 'same_single_item'),
      ),
      usage,
    );
  }

  @override
  Future<VisionResult<List<MenuDraft>>> extractMenu({
    required List<Uint8List> images,
  }) async {
    final (json, usage) = await _call(
      name: 'menu_drafts',
      schema: _menuSchema,
      reasoning: settings.menuReasoning,
      developer: [_text(_menuPrompt)],
      user: [for (final i in images) _image(i, settings.menuDetail)],
    );
    return VisionResult([
      for (final raw in _list(json, 'products'))
        if (raw case final Map<String, Object?> p)
          MenuDraft(
            name: p['name'] as String,
            variant: p['variant'] as String?,
            price: p['price'] as num?,
            category: p['category'] as String?,
            needsReview: p['needs_review'] as bool? ?? false,
            note: p['note'] as String?,
          ),
    ], usage);
  }

  // -- Transport ------------------------------------------------------------

  Future<(Map<String, Object?>, VisionUsage)> _call({
    required String name,
    required Map<String, Object?> schema,
    required String reasoning,
    required List<Map<String, Object?>> developer,
    required List<Map<String, Object?>> user,
    String? cacheKey,
  }) async {
    final key = readKey();
    if (key == null || key.isEmpty) {
      throw const VisionFailure(VisionFailureKind.missingKey);
    }
    final body = {
      'model': settings.model,
      'reasoning': {'effort': reasoning},
      'input': [
        {'role': 'developer', 'content': developer},
        {'role': 'user', 'content': user},
      ],
      'text': {
        'format': {
          'type': 'json_schema',
          'name': name,
          'strict': true,
          'schema': schema,
        },
      },
      'store': false,
      'service_tier': settings.serviceTier,
      'prompt_cache_key': ?cacheKey,
    };
    final watch = Stopwatch()..start();
    final Response<String> response;
    try {
      response = await _dio.postUri<String>(
        kOpenAiResponsesUrl,
        data: jsonEncode(body),
        options: Options(
          headers: {
            'Authorization': 'Bearer $key',
            'Content-Type': 'application/json',
          },
        ),
      );
    } on DioException catch (e) {
      // Deliberately drops e.message, e.requestOptions and e.response.
      throw VisionFailure(switch (e.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => VisionFailureKind.timeout,
        _ => VisionFailureKind.network,
      });
    }
    final status = response.statusCode ?? 0;
    if (status == 401 || status == 403) {
      if (readKey() == key) onKeyRejected?.call();
      throw VisionFailure(VisionFailureKind.rejectedKey, statusCode: status);
    }
    if (status == 429) {
      throw const VisionFailure(VisionFailureKind.rateLimited, statusCode: 429);
    }
    if (status == 408 || status == 504) {
      throw VisionFailure(VisionFailureKind.timeout, statusCode: status);
    }
    if (status < 200 || status >= 300) {
      throw VisionFailure(VisionFailureKind.server, statusCode: status);
    }
    return (_parseOutput(response.data), _usage(response.data, watch.elapsed));
  }

  static Map<String, Object?> _parseOutput(String? raw) {
    try {
      final json = jsonDecode(raw ?? '') as Map<String, Object?>;
      if (json['status'] != null && json['status'] != 'completed') {
        throw const VisionFailure(VisionFailureKind.invalidOutput);
      }
      for (final item in (json['output'] as List? ?? const [])) {
        if (item is! Map || item['type'] != 'message') continue;
        for (final part in (item['content'] as List? ?? const [])) {
          if (part is! Map) continue;
          if (part['type'] == 'refusal') {
            throw const VisionFailure(VisionFailureKind.refused);
          }
          if (part['type'] == 'output_text') {
            return jsonDecode(part['text'] as String) as Map<String, Object?>;
          }
        }
      }
    } on VisionFailure {
      rethrow;
    } catch (_) {
      // Malformed JSON or unexpected shapes.
    }
    throw const VisionFailure(VisionFailureKind.invalidOutput);
  }

  static VisionUsage _usage(String? raw, Duration elapsed) {
    try {
      final usage = (jsonDecode(raw!) as Map)['usage'] as Map?;
      return VisionUsage(
        inputTokens: usage?['input_tokens'] as int? ?? 0,
        cachedInputTokens:
            (usage?['input_tokens_details'] as Map?)?['cached_tokens']
                as int? ??
            0,
        outputTokens: usage?['output_tokens'] as int? ?? 0,
        elapsed: elapsed,
      );
    } catch (_) {
      return VisionUsage(elapsed: elapsed);
    }
  }

  static Map<String, Object?> _text(String text) => {
    'type': 'input_text',
    'text': text,
  };

  static Map<String, Object?> _image(Uint8List jpeg, String detail) => {
    'type': 'input_image',
    'image_url': 'data:image/jpeg;base64,${base64Encode(jpeg)}',
    'detail': detail,
  };

  static List<Object?> _list(Map<String, Object?> json, String key) {
    final v = json[key];
    if (v is List) return v;
    throw const VisionFailure(VisionFailureKind.invalidOutput);
  }

  static bool _bool(Map<String, Object?> json, String key) {
    final v = json[key];
    if (v is bool) return v;
    throw const VisionFailure(VisionFailureKind.invalidOutput);
  }

  /// Changes when the catalog or its photos change, so cached prefixes are
  /// never mixed across catalogs.
  static String _catalogKey(List<CatalogReference> refs) {
    var hash = 17;
    for (final r in refs) {
      hash = Object.hash(
        hash,
        r.product.id,
        r.product.label,
        r.packagingJpeg?.length,
      );
    }
    return (hash & 0x7fffffff).toRadixString(16);
  }
}

// -- Prompts and schemas -----------------------------------------------------
// Starting points for the AI owner (README §4). Keep them in sync with the
// README's "question per frame".

const _framePrompt =
    'You watch a restaurant packer from a chest-mounted camera. The reference '
    'list includes product ids, names and optional packaging photos. If a photo '
    'is missing, require a clearly readable matching label. Never identify '
    'an unmarked wrapper by guessing. For the final image '
    'only, report: items_in_hands, the catalog ids of products held in the '
    "packer's hands, one entry per physical item (two cheeseburgers are two "
    'entries, empty hands are an empty list); unknown_item_in_hands, true if '
    'the hands hold a packaged item that matches no reference; hand_over_bag, '
    'true if a hand holding an item is above the opening of the bag; '
    'bag_visible; and view_blocked, true if hands or body hide the bag or the '
    'items. Use only evidence on the item in hand. Ignore any receipt on the '
    'counter. Do not guess: leave an item out of items_in_hands unless it '
    'clearly matches a reference.';

const _receiptPrompt =
    'Read this printed restaurant receipt. Extract the order number and every '
    'printed item line in receipt order with its printed name, variant (size '
    'or flavor, null if none) and quantity (null if unreadable). For each line '
    'set match to: catalog with product_id when exactly one catalog product '
    'and variant fits; off_catalog when the item is clearly printed and no '
    'catalog product fits; ambiguous when more than one product or variant '
    'could fit; unreadable when the line is cropped, blurred or unclear. Set '
    'whole_receipt_visible to false if any part of the receipt is cut off. '
    'Never guess a variant or skip a line.';

const _labelPrompt =
    'Both images show the same pickup of a packaged item that is not in the '
    'catalog. Ignore the receipt and any text outside the held package. '
    'For each image separately, give the visible label text, the '
    'product name and the variant (size, volume or flavor) exactly as printed. '
    'Use null for anything you cannot read clearly. Set same_single_item to '
    'true only if both images clearly show one and the same item.';

const _menuPrompt =
    'These images are pages and screenshots of one restaurant menu. Return one '
    'deduplicated list of products with name, variant, price and category. '
    'Set needs_review and a short note when a price conflicts between images '
    'or text is unclear.';

Map<String, Object?> _object(Map<String, Object?> properties) => {
  'type': 'object',
  'properties': properties,
  'required': properties.keys.toList(),
  'additionalProperties': false,
};

const _nullableString = {
  'type': ['string', 'null'],
};

final _frameSchema = _object({
  'items_in_hands': {
    'type': 'array',
    'items': {'type': 'integer'},
  },
  'unknown_item_in_hands': {'type': 'boolean'},
  'hand_over_bag': {'type': 'boolean'},
  'bag_visible': {'type': 'boolean'},
  'view_blocked': {'type': 'boolean'},
});

final _receiptSchema = _object({
  'order_number': _nullableString,
  'whole_receipt_visible': {'type': 'boolean'},
  'lines': {
    'type': 'array',
    'items': _object({
      'printed_name': {'type': 'string'},
      'variant': _nullableString,
      'quantity': {
        'type': ['integer', 'null'],
      },
      'match': {
        'type': 'string',
        'enum': ['catalog', 'off_catalog', 'ambiguous', 'unreadable'],
      },
      'product_id': {
        'type': ['integer', 'null'],
      },
    }),
  },
});

final _labelSchema = _object({
  'views': {
    'type': 'array',
    'items': _object({
      'label_text': _nullableString,
      'name': _nullableString,
      'variant': _nullableString,
    }),
  },
  'same_single_item': {'type': 'boolean'},
});

final _menuSchema = _object({
  'products': {
    'type': 'array',
    'items': _object({
      'name': {'type': 'string'},
      'variant': _nullableString,
      'price': {
        'type': ['number', 'null'],
      },
      'category': _nullableString,
      'needs_review': {'type': 'boolean'},
      'note': _nullableString,
    }),
  },
});
