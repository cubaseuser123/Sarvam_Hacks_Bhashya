/// The seam for live audio. A WebRTC (or WebSocket) session will implement this;
/// screens never import a transport package.
abstract interface class VoiceSession {
  Stream<VoiceEvent> get events;

  /// Read [sentence] aloud from the start. [rate] is 1.0 at normal speed.
  void read(String sentence, double rate);
  void pause();
  void resume();

  /// Start hearing the listener's question; the book is paused.
  void listen();
  void finishListening();

  /// Answer a follow-up that needs the web.
  void searchWeb();

  /// Drop whatever is being heard or searched.
  void cancel();
  void dispose();
}

sealed class VoiceEvent {
  const VoiceEvent();
}

/// Words [0, count) of the sentence have been spoken.
class WordsSpoken extends VoiceEvent {
  const WordsSpoken(this.count);
  final int count;
}

/// The whole sentence has been read; the next one can start.
class SentenceDone extends VoiceEvent {
  const SentenceDone();
}

class Answered extends VoiceEvent {
  const Answered(this.question, this.answer, this.source, {this.fromWeb = false});
  final String question, answer, source;
  final bool fromWeb;
}
