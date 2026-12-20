// Local regression for the portrait, 30 fps IMG_0824.MOV recording.
// Usage: dart run tool/replay_packages.dart /path/to/IMG_0824.MOV [--cropped] [--both]
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:packcheck/features/catalog/package_registration.dart';
import 'package:packcheck/features/packing/data/frame_buffer.dart';
import 'package:packcheck/features/packing/data/package_matcher.dart';
import 'package:packcheck/features/packing/domain/package_tracker.dart';

// Expected appearance windows (seconds) are checked only after recognition.
const _items = [
  ('COCA COLA 0.5 PET', 2.8, 6.3),
  ('FANTA 0.5 PET', 8.7, 11.4),
  ('FUSE TEA PERSIK 0.5', 14.0, 17.6),
  ('KETCHUP CHILI', 19.9, 21.6),
  ('SARIMSOQLI', 24.0, 25.5),
  ('PISHLOQLI', 27.0, 29.0),
];

// Register full frames by default. The optional pre-cropped comparison uses
// the old manual FFmpeg boxes (width:height:left:top) at the same timestamps.
typedef _Shot = (double, String);
const _galleries = [
  [
    (4.8, '468:468:168:384'),
    (9.8, '560:560:82:340'),
    (15.1, '592:592:16:388'),
    (20.6, '540:540:124:638'),
    (24.7, '780:780:0:528'),
    (27.8, '680:680:72:632'),
  ],
  [
    (4.5, '544:544:176:8'),
    (9.5, '580:580:54:82'),
    (15.5, '496:496:120:400'),
    (20.4, '616:616:24:700'),
    (24.9, '656:656:128:620'),
    (27.6, '740:740:54:574'),
  ],
];

Future<Map<int, PackageSignature>> _references(
  String video,
  List<_Shot> shots,
  bool cropped,
) async {
  final catalog = <int, PackageSignature>{};
  for (final (id, (time, crop)) in shots.indexed) {
    final photo = await Process.run('ffmpeg', [
      '-v',
      'error',
      '-ss',
      '$time',
      '-i',
      video,
      '-frames:v',
      '1',
      if (cropped) ...['-vf', 'crop=$crop,scale=384:384'],
      '-q:v',
      '2',
      '-f',
      'image2pipe',
      '-c:v',
      'mjpeg',
      '-',
    ], stdoutEncoding: null);
    if (photo.exitCode != 0) throw StateError(photo.stderr);
    final bytes = photo.stdout as Uint8List;
    final image = img.decodeJpg(registerPackagePhoto(bytes))!;
    catalog[id] = PackageImage.photo(image).reference()!;
  }
  return catalog;
}

// FFmpeg applies the phone's rotation. Stream camera-sized BGRA buffers
// to the actual matcher without storing the decoded video on disk.
Future<List<int?>> _replay(
  String video,
  List<_Shot> shots,
  Map<int, PackageSignature> catalog,
) async {
  final decoder = await Process.start('ffmpeg', [
    '-v',
    'error',
    '-i',
    video,
    '-vf',
    'fps=30,scale=720:1280',
    '-pix_fmt',
    'bgra',
    '-f',
    'rawvideo',
    '-',
  ]);
  final errors = stderr.addStream(decoder.stderr);
  final bytes = Uint8List(720 * 1280 * 4);
  final frame = FrameBuffer(
    width: 720,
    height: 1280,
    format: FrameFormat.bgra8888,
    planes: [FramePlane(bytes: bytes, bytesPerRow: 720 * 4)],
  );
  final results = <int?>[];
  var filled = 0;
  await for (final chunk in decoder.stdout) {
    var start = 0;
    while (start < chunk.length) {
      final length = math.min(bytes.length - filled, chunk.length - start);
      bytes.setRange(filled, filled + length, chunk, start);
      start += length;
      filled += length;
      if (filled == bytes.length) {
        // Exclude the source frame plus a neighbor on each side for seek
        // rounding. A skipped frame supplies no evidence to the tracker.
        final heldOut = shots.any(
          (p) => (results.length - (p.$1 * 30).round()).abs() <= 1,
        );
        results.add(heldOut ? null : PackageImage.camera(frame).match(catalog));
        filled = 0;
      }
    }
  }
  await errors;
  if (await decoder.exitCode != 0 || filled != 0) {
    throw StateError('Video decode failed');
  }
  return results;
}

Future<void> main(List<String> args) async {
  final cropped = args.contains('--cropped');
  final both = args.contains('--both');
  final video = args.where((a) => a != '--cropped' && a != '--both').single;
  final catalogs = [
    for (final shots in _galleries) await _references(video, shots, cropped),
  ];
  stdout.writeln(
    'Registering ${cropped ? 'pre-cropped photos' : 'full frames'}',
  );
  if (both) {
    stdout.writeln('Two views per product');
    final combined = {
      for (final id in catalogs.first.keys)
        id: PackageSignature.combine(catalogs.map((c) => c[id]!))!,
    };
    _score(
      await _replay(video, _galleries.expand((g) => g).toList(), combined),
    );
  } else {
    for (final (index, shots) in _galleries.indexed) {
      stdout.writeln('Reference set ${index + 1}');
      _score(await _replay(video, shots, catalogs[index]));
    }
  }
}

void _score(List<int?> results) {
  for (final step in [3, 4, 5, 6]) {
    for (var offset = 0; offset < step; offset++) {
      final tracker = PackageTracker();
      final events = <(int, double)>[];
      for (var i = offset; i < results.length; i += step) {
        final last = tracker.visible;
        tracker.observe(
          results[i],
          DateTime.fromMillisecondsSinceEpoch((i * 1000 / 30).round()),
        );
        final id = tracker.visible;
        if (id != null && id != last) events.add((id, i / 30));
      }
      final pass =
          events.length == _items.length &&
          events.indexed.every((pair) {
            final (i, (id, at)) = pair;
            return i == id && _items[i].$2 <= at && at <= _items[i].$3;
          });
      if (!pass) exitCode = 1;
      stdout.writeln(
        '${30 / step} fps, offset $offset  ${pass ? 'PASS' : 'FAIL'}  '
        '${events.map((e) => '${_items[e.$1].$1} @ ${e.$2.toStringAsFixed(2)}').join(', ')}',
      );
    }
  }
}
