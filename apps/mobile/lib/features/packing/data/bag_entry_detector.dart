import '../domain/bag_frame.dart';
import 'frame_buffer.dart';

abstract interface class BagEntryDetector {
  Future<BagFrame> detect(FrameBuffer frame, int rotation, DateTime at);
  Future<void> close();
}
