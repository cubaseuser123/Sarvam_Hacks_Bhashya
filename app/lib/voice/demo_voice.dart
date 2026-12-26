import 'dart:async';

import 'voice.dart';

/// Stands in for live audio: makes no sound and hears nothing. Words light up on a
/// timer and questions get the sample answers from the design.
class DemoVoice implements VoiceSession {
  final _events = StreamController<VoiceEvent>.broadcast();
  Timer? _words, _reply;
  int _total = 0, _spoken = 0, _ms = 200;

  /// Ticks of silence before the next sentence.
  static const _gap = 6;

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  void read(String sentence, double rate) {
    _total = sentence.split(' ').length;
    _spoken = 0;
    _ms = (200 / rate).round();
    _events.add(const WordsSpoken(0));
    resume();
  }

  @override
  void resume() {
    _words?.cancel();
    if (_spoken >= _total + _gap) return;
    _words = Timer.periodic(Duration(milliseconds: _ms), (timer) {
      if (++_spoken <= _total) _events.add(WordsSpoken(_spoken));
      if (_spoken < _total + _gap) return;
      timer.cancel();
      _events.add(const SentenceDone());
    });
  }

  @override
  void pause() => _words?.cancel();

  @override
  void listen() => pause();

  @override
  void finishListening() => _events.add(
    const Answered(
      'wait, explain this layout part in simple words',
      'The app first understands the page: what is a heading, what is a diagram, what is code. Only then does it start reading.',
      'From the book, page 31',
    ),
  );

  @override
  void searchWeb() {
    _reply?.cancel();
    _reply = Timer(const Duration(milliseconds: 2500), () {
      _events.add(
        const Answered(
          "What's the latest figure?",
          'This is a sample answer. A real web check arrives with the backend.',
          'From the web, not the author',
          fromWeb: true,
        ),
      );
    });
  }

  @override
  void cancel() => _reply?.cancel();

  @override
  void dispose() {
    _words?.cancel();
    _reply?.cancel();
    _events.close();
  }
}
