import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../data/packing_store.dart';
import '../domain/packing_view.dart';
import 'session.dart';

final sessionProvider = ChangeNotifierProvider.autoDispose
    .family<PackingSession?, bool>((ref, replay) {
      final store = ref.watch(storeProvider).value;
      if (store == null) return null;
      final session = PackingSession(store, _hapticFeedback, replay: replay);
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
