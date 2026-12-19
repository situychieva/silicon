import 'dart:convert';
import 'dart:io';

import '../domain/catalog_index.dart';

/// Appends one JSON object per line, for offline comparison with labeled
/// clips. Local predictions only ever go here: they never tick a line, clear
/// an alert or verify an order.
class MatchLog {
  MatchLog._(this.file, this._sink);

  static Future<MatchLog> start(
    Directory directory, {
    required Map<String, Object?> header,
  }) async {
    await directory.create(recursive: true);
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(
      RegExp(r'[:.]'),
      '-',
    );
    final file = File('${directory.path}/$stamp.jsonl');
    final log = MatchLog._(file, file.openWrite(mode: FileMode.append));
    log._write({'type': 'session', ...header});
    return log;
  }

  final File file;
  final IOSink _sink;
  bool _closed = false;

  /// [seq] is the frame sequence number, matching `frame.seq` on the packing
  /// WebSocket when running beside the live stream.
  void frame({
    required int seq,
    required DateTime capturedAt,
    required String source,
    String? sourceName,
    required Shortlist shortlist,
    required Map<int, String> labels,
    required FrameTiming timing,
  }) {
    _write({
      'type': 'frame',
      'seq': seq,
      'ts': capturedAt.millisecondsSinceEpoch,
      'source': source,
      'source_name': ?sourceName,
      'top': [
        for (final m in shortlist.matches)
          {
            'product_id': m.productId,
            'label': labels[m.productId],
            'score': _round(m.score),
          },
      ],
      'lead': shortlist.lead == null ? null : _round(shortlist.lead!),
      'ms': timing.toJson(),
    });
  }

  void event(String name, [Map<String, Object?> data = const {}]) => _write({
    'type': name,
    'ts': DateTime.now().millisecondsSinceEpoch,
    ...data,
  });

  void _write(Map<String, Object?> json) {
    if (!_closed) _sink.writeln(jsonEncode(json));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sink.flush();
    await _sink.close();
  }

  static double _round(double v) => (v * 10000).round() / 10000;
}

/// Milliseconds spent on one analyzed frame.
class FrameTiming {
  const FrameTiming({
    required this.preprocess,
    required this.encode,
    required this.search,
    required this.total,
  });

  final double preprocess;
  final double encode;
  final double search;

  /// From capture to shortlist.
  final double total;

  Map<String, double> toJson() => {
    'preprocess': _r(preprocess),
    'encode': _r(encode),
    'search': _r(search),
    'total': _r(total),
  };

  static double _r(double v) => (v * 10).round() / 10;
}
