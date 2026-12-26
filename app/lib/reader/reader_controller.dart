import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models.dart';
import '../data/seed.dart';
import '../data/store.dart';
import '../voice/voice.dart';

/// What the reader screen is showing.
enum ReaderView { read, figure, walk, code, listen, answer, web }

class ReaderController extends ChangeNotifier {
  ReaderController(this.store, this.book, this.voice) {
    _sub = voice.events.listen(_onVoice);
    _readSentence();
  }

  final AppStore store;
  final Book book;
  final VoiceSession voice;
  late final StreamSubscription<VoiceEvent> _sub;
  Timer? _autoReturn;

  ReaderView view = ReaderView.read;
  bool playing = true;
  bool literal = false;
  int step = 1;
  int wordsSpoken = 0;
  Answered? answer;

  /// Set by the screen: with a screen reader on, an answer stays until it is left.
  bool screenReader = false;

  String get sentence => sentences[book.cursor % sentences.length];
  String get previous =>
      book.cursor == 0 ? previousSentence : sentences[(book.cursor - 1) % sentences.length];
  double get _rate => switch (store.prefs.pace) {
    Pace.slow => .8,
    Pace.normal => 1,
    Pace.fast => 1.25,
  };
  bool get busy => store.prefs.mode == Mode.busy;

  void _readSentence() {
    voice.read(sentence, _rate);
    if (!playing) voice.pause();
  }

  /// How long the answer stays up before the book goes on.
  static const answerWait = Duration(seconds: 8);

  /// The book resumes by itself after an answer, and in busy mode after a figure.
  /// Call this whenever the view, the mode or play/pause changes.
  void _arm() {
    _autoReturn?.cancel();
    if (!playing) return;
    final wait = switch (view) {
      ReaderView.answer when !screenReader => answerWait,
      ReaderView.figure when busy => const Duration(seconds: 5),
      _ => null,
    };
    if (wait != null) _autoReturn = Timer(wait, () => show(ReaderView.read));
  }

  void show(ReaderView next) {
    if (view == ReaderView.listen || view == ReaderView.web) voice.cancel();
    view = next;
    if (next == ReaderView.walk) step = 0;
    if (next == ReaderView.read) {
      playing = true;
      voice.resume();
    } else {
      voice.pause();
    }
    _arm();
    notifyListeners();
  }

  /// The "Figure next" button.
  void openFigure() => show(store.prefs.depth == Depth.zoom1 && !busy ? ReaderView.walk : ReaderView.figure);

  void togglePlay() {
    playing = !playing;
    // Play on an answer means "carry on with the book".
    if (view == ReaderView.answer && playing) return show(ReaderView.read);
    if (view == ReaderView.read) playing ? voice.resume() : voice.pause();
    _arm();
    notifyListeners();
  }

  void repeat() {
    playing = true;
    view = ReaderView.read;
    _readSentence();
    _arm();
    notifyListeners();
  }

  void skip() {
    store.remember(
      MemoryItem(
        kind: MemoryKind.missed,
        text: sentence,
        note: 'You skipped this in ${book.title}.',
        tag: 'Skipped',
      ),
    );
    store.moveCursor(book, book.cursor + 1);
    repeat();
  }

  void listen() {
    show(ReaderView.listen);
    voice.listen();
  }

  void finishListening() => voice.finishListening();

  void searchWeb() {
    show(ReaderView.web);
    voice.searchWeb();
  }

  void save() {
    final a = answer;
    if (a == null) return;
    store.remember(
      MemoryItem(kind: MemoryKind.saved, text: a.answer, note: 'Saved from your question', tag: ''),
    );
  }

  void setStep(int next) {
    step = next % pipeline.length;
    notifyListeners();
  }

  void toggleLiteral() {
    literal = !literal;
    notifyListeners();
  }

  /// Called after settings change.
  void refresh() {
    if (view == ReaderView.read) _readSentence();
    _arm();
    notifyListeners();
  }

  void _onVoice(VoiceEvent event) {
    switch (event) {
      case WordsSpoken(:final count):
        wordsSpoken = count;
      case SentenceDone():
        if (view != ReaderView.read || !playing) return;
        store.moveCursor(book, book.cursor + 1);
        _readSentence();
      case Answered():
        answer = event;
        view = ReaderView.answer;
        _arm();
        store.remember(
          MemoryItem(
            kind: MemoryKind.question,
            text: event.question,
            note: event.answer,
            tag: event.fromWeb ? 'Web' : 'From book',
          ),
        );
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _autoReturn?.cancel();
    _sub.cancel();
    voice.dispose();
    super.dispose();
  }
}
