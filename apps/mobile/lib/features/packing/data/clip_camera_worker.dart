import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'frame_buffer.dart';
import 'mobile_clip_encoder.dart';

/// One worker per packing session. The matcher sends only one frame at a
/// time. A worker error or exit must complete that request, never hang it.
class ClipCameraWorker {
  final _inbox = ReceivePort();
  late final _replies = StreamIterator<dynamic>(_inbox);
  late final SendPort _requests;
  Isolate? _worker;

  Future<void> start() async {
    _worker = await Isolate.spawn(
      _process,
      _inbox.sendPort,
      onError: _inbox.sendPort,
      onExit: _inbox.sendPort,
      debugName: 'MobileCLIP camera',
    );
    _requests = await _receive<SendPort>();
  }

  Future<Float32List> convert(FrameBuffer frame, int rotation) {
    _requests.send((frame, rotation));
    return _receive<Float32List>();
  }

  Future<T> _receive<T>() async {
    if (await _replies.moveNext() && _replies.current is T) {
      return _replies.current as T;
    }
    throw StateError('Camera preprocessing stopped');
  }

  void close() {
    _worker?.kill();
    _inbox.close();
  }

  static void _process(SendPort replies) {
    final frames = ReceivePort();
    final tensor = Float32List(3 * clipSide * clipSide);
    replies.send(frames.sendPort);
    frames.listen((input) {
      // Sending copies the result, so the worker can reuse its buffer.
      replies.send(
        clipCameraInput(input as (FrameBuffer, int), output: tensor),
      );
    });
  }
}
