import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../data/mobile_clip_matcher.dart';
import '../data/packing_store.dart';
import 'session.dart';

final mobileClipIndexProvider = Provider<MobileClipIndex?>(
  (_) => const bool.fromEnvironment('MOBILECLIP') ? MobileClipIndex() : null,
);

final sessionProvider = ChangeNotifierProvider.autoDispose<PackingSession?>((
  ref,
) {
  final store = ref.watch(storeProvider).value;
  if (store == null) return null;
  final index = ref.watch(mobileClipIndexProvider);
  final session = PackingSession(
    store,
    _hapticFeedback,
    mobileClip: index == null ? null : MobileClipMatcher.withIndex(index),
  );
  unawaited(
    session.load().catchError((Object _) {
      session.loadFailed();
    }),
  );
  return session;
});

Future<void> _hapticFeedback(Cue cue) async {
  try {
    await switch (cue) {
      Cue.warning => HapticFeedback.heavyImpact(),
      Cue.added || Cue.verified => HapticFeedback.lightImpact(),
    };
  } on PlatformException {
    // The visual cue remains available.
  }
}
