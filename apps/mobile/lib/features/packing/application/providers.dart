import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../vision/application/vision_providers.dart';
import '../data/packing_store.dart';
import '../domain/packing_view.dart';
import 'session.dart';
import 'speech_queue.dart';

final sessionProvider = ChangeNotifierProvider.autoDispose
    .family<PackingSession?, bool>((ref, replay) {
      final store = ref.watch(storeProvider).value;
      if (store == null) return null;
      final audio = _Audio();
      ref.onDispose(audio.stop);
      ref.listen(
        announceItemsProvider,
        (_, next) => audio.announceItems = next.value ?? true,
        fireImmediately: true,
      );
      final session = PackingSession(
        store,
        ref.watch(visionClientProvider),
        audio.play,
        replay: replay,
      );
      unawaited(
        session.load().catchError((Object _) {
          session.loadFailed();
        }),
      );
      return session;
    });

/// Whether item names are spoken as they go into the bag. On by default.
final announceItemsProvider = AsyncNotifierProvider<AnnounceItems, bool>(
  AnnounceItems.new,
);

class AnnounceItems extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      (await ref.watch(storeProvider.future)).announceItems();

  Future<void> set(bool on) async {
    state = AsyncData(on);
    try {
      await (await ref.read(storeProvider.future)).setAnnounceItems(on);
    } on Object {
      /* The choice still applies until the app restarts. */
    }
  }
}

/// What the packing screen shows right now.
final packingViewProvider = Provider.autoDispose<PackingView>(
  (ref) =>
      ref.watch(sessionProvider(false))?.view ?? const ScanView.searching(),
);

/// Sounds, vibration and speech for packing cues. See [SpeechQueue] for
/// which phrase plays when.
class _Audio {
  _Audio() {
    _speech = SpeechQueue(_open);
  }
  late final SpeechQueue _speech;
  bool announceItems = true;

  void stop() => _speech.close();

  void play(Cue cue, String words, DateTime? at) {
    try {
      if (cue == Cue.warning) {
        unawaited(HapticFeedback.heavyImpact());
        unawaited(SystemSound.play(SystemSoundType.alert));
      } else if (cue == Cue.added || cue == Cue.verified) {
        unawaited(HapticFeedback.lightImpact());
        unawaited(SystemSound.play(SystemSoundType.click));
      }
    } on PlatformException {
      /* The visual cue remains available. */
    }
    if (cue == Cue.added && !announceItems) return;
    _speech.add(cue, words, at);
  }

  Future<Speaker> _open() async {
    final voice = FlutterTts();
    voice.setStartHandler(() {
      final capture = _speech.capture;
      if (capture != null) {
        debugPrint(
          'Capture to speech: ${DateTime.now().difference(capture).inMilliseconds} ms',
        );
      }
      _speech.started();
    });
    voice.setCompletionHandler(_speech.ended);
    voice.setCancelHandler(_speech.ended);
    voice.setErrorHandler((_) => _speech.ended());
    await voice.setLanguage('en-US');
    // Queue on Android too: by default it drops a phrase that is playing.
    if (Platform.isAndroid) await voice.setQueueMode(1);
    return _Tts(voice);
  }
}

class _Tts implements Speaker {
  _Tts(this.voice);
  final FlutterTts voice;
  @override
  Future<void> speak(String words) => voice.speak(words);
  @override
  Future<void> stop() => voice.stop();
}
