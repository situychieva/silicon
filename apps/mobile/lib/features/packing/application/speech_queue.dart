import 'dart:async';

import 'session.dart';

/// The text-to-speech engine as [SpeechQueue] sees it. The engine reports
/// back through [SpeechQueue.started] and [SpeechQueue.ended].
abstract interface class Speaker {
  Future<void> speak(String words);
  Future<void> stop();
}

/// Speaks one phrase at a time, most important first.
///
/// - Item names are the least important. A newer cue replaces an item name
///   that has not started, and any other cue cuts off one that is playing.
/// - An item name never interrupts an instruction or warning.
/// - "Order verified" drops everything still waiting and cuts off whatever is
///   playing: earlier warnings for the order no longer apply.
///
/// The engine's callbacks do not say which phrase they belong to. An end is
/// only accepted after the current phrase has started, so the late cancel of a
/// phrase that was cut off cannot end the one that replaced it.
class SpeechQueue {
  SpeechQueue(
    this._open, {
    this.startTimeout = const Duration(seconds: 8),
    this.perCharacter = const Duration(milliseconds: 120),
  });

  final Future<Speaker> Function() _open;

  /// How long to wait for a phrase to start before moving on.
  final Duration startTimeout;

  /// Once started, a phrase may run 3 s plus this per character.
  final Duration perCharacter;

  Future<Speaker>? _speaker;
  final _waiting = <(Cue, String, DateTime?)>[];
  Cue? _current;
  String _words = '';
  bool _started = false, _stopFirst = false, _closed = false;
  int _id = 0;
  Timer? _watchdog;

  /// When the camera frame behind the current phrase was captured.
  DateTime? capture;

  /// The cue being spoken, or null when quiet.
  Cue? get current => _current;
  int get waiting => _waiting.length;

  void add(Cue cue, String words, DateTime? at) {
    if (_closed || words.isEmpty) return;
    if (cue == Cue.verified) {
      _waiting.clear();
    } else {
      _waiting.removeWhere((w) => w.$1 == Cue.added || w.$2 == words);
    }
    _waiting.add((cue, words, at));
    final playing = _current;
    if (playing == null) {
      unawaited(_next());
    } else if (cue == Cue.verified ||
        (cue != Cue.added && playing == Cue.added)) {
      _stopFirst = true;
      _finish(_id);
    }
  }

  void started() {
    if (_current == null || _started) return;
    _started = true;
    _arm(const Duration(seconds: 3) + perCharacter * _words.length, _id);
  }

  /// The engine finished, cancelled or failed a phrase.
  void ended() {
    if (_current != null && _started) _finish(_id);
  }

  void close() {
    _closed = true;
    _waiting.clear();
    _watchdog?.cancel();
    _current = null;
    unawaited(_speaker?.then((s) => s.stop()).catchError((Object _) {}));
  }

  Future<void> _next() async {
    if (_current != null || _closed || _waiting.isEmpty) return;
    final (cue, words, at) = _waiting.removeAt(0);
    final id = ++_id;
    _current = cue;
    _words = words;
    _started = false;
    _arm(startTimeout, id);
    try {
      final speaker = await (_speaker ??= _open());
      if (_stopFirst) {
        _stopFirst = false;
        await speaker.stop();
      }
      if (id != _id || _closed) return;
      capture = at;
      await speaker.speak(words);
    } on Object {
      _finish(id);
    }
  }

  void _arm(Duration after, int id) {
    _watchdog?.cancel();
    _watchdog = Timer(after, () => _finish(id));
  }

  void _finish(int id) {
    if (id != _id || _current == null) return;
    _watchdog?.cancel();
    _current = null;
    unawaited(_next());
  }
}
