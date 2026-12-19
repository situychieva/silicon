import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../vision/application/vision_providers.dart';
import '../data/packing_store.dart';
import '../domain/packing_view.dart';
import 'session.dart';

final sessionProvider = ChangeNotifierProvider.autoDispose
    .family<PackingSession?, bool>((ref, replay) {
      final store = ref.watch(storeProvider).value;
      if (store == null) return null;
      final audio = _Audio();
      ref.onDispose(audio.stop);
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

/// What the packing screen shows right now.
final packingViewProvider = Provider.autoDispose<PackingView>(
  (ref) =>
      ref.watch(sessionProvider(false))?.view ?? const ScanView.searching(),
);

class _Audio {
  FlutterTts? _voice;
  DateTime? _capture;
  void stop() {
    _voice?.stop();
  }

  Future<void> play(Cue cue, String words, DateTime? at) async {
    try {
      if (cue == Cue.warning) {
        unawaited(HapticFeedback.heavyImpact());
        unawaited(SystemSound.play(SystemSoundType.alert));
      } else if (cue == Cue.added || cue == Cue.verified) {
        unawaited(HapticFeedback.lightImpact());
        unawaited(SystemSound.play(SystemSoundType.click));
      }
      if (words.isEmpty) return;
      if (_voice == null) {
        final voice = _voice = FlutterTts();
        voice.setStartHandler(() {
          final capture = _capture;
          if (capture != null) {
            debugPrint(
              'Capture to speech: ${DateTime.now().difference(capture).inMilliseconds} ms',
            );
          }
        });
        await voice.setLanguage('en-US');
      }
      _capture = at;
      await _voice!.speak(words);
    } on PlatformException {
      /* The visual warning remains available. */
    }
  }
}
