import '../data/models.dart';

/// The seam for live audio; screens never import a transport package.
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

/// A session that moves through the book by itself: the server. It reports where it is,
/// so the app does not call [VoiceSession.read] on it.
abstract interface class LiveSession implements VoiceSession {
  /// Read on from this block.
  void jumpTo(String blockId, int chapter);

  /// Leave out the current block; the server records it as skipped.
  void skip();

  /// Explain the current figure step by step.
  void walkThrough();

  /// Whether the mic is held back, so background noise is not taken for a question.
  bool get muted;
  set muted(bool value);

  /// Called after a setting changes mid-book.
  void applySettings(Prefs prefs);

  /// Ask about one saved line aloud and listen for the answer, which comes back graded.
  void askQuiz(String id, String line);

  /// Try the server again after giving up on it.
  void retry();
}

sealed class VoiceEvent {
  const VoiceEvent();
}

/// What the server is doing. [paused] also covers the end of a chapter.
enum Phase { reading, explaining, listening, followup, paused, recall }

class PhaseChanged extends VoiceEvent {
  const PhaseChanged(this.phase);
  final Phase phase;
}

/// The server has moved to this block.
class Moved extends VoiceEvent {
  const Moved(this.blockId, this.chapter, {this.unreadable = false});
  final String blockId;
  final int chapter;
  final bool unreadable;
}

/// One part of a figure is being explained.
class Highlighted extends VoiceEvent {
  const Highlighted(this.regionId, this.label, [this.blockId]);
  final String regionId, label;

  /// The figure the part belongs to.
  final String? blockId;
}

/// The question the server has just asked about a saved line.
class QuizAsked extends VoiceEvent {
  const QuizAsked(this.id, this.question);
  final String id, question;
}

/// The reading language was changed by voice, as a tag such as hi-IN.
class LanguageSet extends VoiceEvent {
  const LanguageSet(this.tag, this.message);
  final String tag, message;
}

/// A setting other than the language was changed by voice; [change] puts it in the app's.
class SettingSet extends VoiceEvent {
  const SettingSet(this.change, this.message);
  final void Function(Prefs prefs) change;
  final String message;
}

/// How well a quiz answer showed the line was understood.
class QuizGraded extends VoiceEvent {
  const QuizGraded(this.id, this.mastery);
  final String id;
  final Mastery mastery;
}

/// How loud you and the model are right now, each 0 (silent) to 1.
class Levels extends VoiceEvent {
  const Levels(this.you, this.model);
  final double you, model;
}

/// [down] is being retried, [lost] has been given up on until asked again.
enum LinkState { up, down, lost }

/// The call to the server dropped or came back. After [LinkState.up] the server has started
/// afresh, so the screen says again where it was.
class Link extends VoiceEvent {
  const Link(this.state);
  final LinkState state;
}

/// The server says this belongs in Memory: asked to be saved, or a question not answered.
class Remembered extends VoiceEvent {
  const Remembered(this.kind, this.text, this.note);
  final MemoryKind kind;
  final String text, note;
}

/// Something worth telling the listener, such as a failure.
class Notice extends VoiceEvent {
  const Notice(this.message);
  final String message;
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
