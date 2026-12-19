import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../data/packing_store.dart';
import '../domain/packing_view.dart';
import 'session.dart';

final sessionProvider = ChangeNotifierProvider.autoDispose
    .family<PackingSession?, bool>((ref, replay) {
      final store = ref.watch(storeProvider).value;
      if (store == null) return null;
      final audio = _Audio();
      ref.onDispose(audio.stop);
      final session = PackingSession(store, audio.play, replay: replay);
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
  void stop() {
    _voice?.stop();
  }

  Future<void> play(Cue cue, String words) async {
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
        await voice.setLanguage('en-US');
      }
      await _voice!.speak(words);
    } on PlatformException {
      /* The visual warning remains available. */
    }
  }
}
