import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models.dart';
import '../data/seed.dart';
import '../data/store.dart';
import '../voice/chime.dart';
import '../voice/voice.dart';

/// What the reader screen is showing. [explain] is a figure or code sample from the server.
enum ReaderView { read, figure, walk, code, listen, answer, web, explain }

class ReaderController extends ChangeNotifier {
  ReaderController(this.store, this.book, this.voice, {this.text}) {
    _sub = voice.events.listen(_onVoice);
    final opened = text;
    if (opened != null) {
      // The server knows where this book was left.
      final at = opened.lastBlockId == null ? -1 : opened.indexOf(opened.lastBlockId!);
      book.cursor = at < 0 ? 0 : at;
      book.chapter = opened.index;
    }
    _readSentence();
    if (live != null) {
      starting = true;
      _giveUpAfter(30);
    }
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

  /// The server chapter being read; null for the sample books.
  ChapterText? text;

  /// Set by the screen to show the listener what the server reports.
  void Function(String message)? onNotice;

  /// Set while the call to the server is down.
  LinkState? link;

  /// From opening a server book until its voice is first heard.
  bool starting = false;
  Timer? _startLimit;

  // ponytail: a phone that reports no audio level would otherwise wait for ever.
  void _giveUpAfter(int seconds) {
    _startLimit?.cancel();
    _startLimit = Timer(Duration(seconds: seconds), () {
      _started();
      notifyListeners();
    });
  }

  void _started() {
    starting = false;
    _startLimit?.cancel();
  }

  /// Set while the AI has asked about something and waits for the answer.
  bool asking = false;

  /// The figure part being explained.
  Highlighted? highlight;

  /// Apart from the rest: it changes ten times a second and only the mic ring needs it.
  final levels = ValueNotifier<Levels?>(null);

  /// Until the server reports a block of the open chapter, its reports are about something else:
  /// it starts on its demo book before it hears which book was asked for.
  var _inStep = false;

  LiveSession? get live => voice is LiveSession ? voice as LiveSession : null;

  Block? get block {
    final blocks = text?.blocks;
    if (blocks == null || blocks.isEmpty) return null;
    return blocks[book.cursor.clamp(0, blocks.length - 1)];
  }

  /// The figure being talked about: the one whose part is lit, else one at or beside
  /// where the book is, which is what the server answers questions from.
  Block? get figure {
    final blocks = text?.blocks;
    if (blocks == null) return null;
    if (highlight?.blockId case final id?) {
      final lit = text!.indexOf(id);
      if (lit >= 0) return blocks[lit];
    }
    for (final off in const [0, -1, 1, -2, 2]) {
      final i = position + off;
      if (i >= 0 && i < blocks.length && blocks[i].type == 'diagram') return blocks[i];
    }
    return null;
  }

  /// Set by the screen: with a screen reader on, an answer stays until it is left.
  bool screenReader = false;

  String get sentence => text == null ? sentences[book.cursor % sentences.length] : block?.text ?? '';

  String get previous {
    final blocks = text?.blocks;
    if (blocks == null) {
      return book.cursor == 0 ? previousSentence : sentences[(book.cursor - 1) % sentences.length];
    }
    return book.cursor == 0 || blocks.isEmpty
        ? ''
        : blocks[(book.cursor - 1).clamp(0, blocks.length - 1)].text;
  }

  bool get busy => store.prefs.mode == Mode.busy;

  /// The number of sentences in the chapter, and which one is being read.
  int get length => text?.blocks.length ?? sentences.length;
  int get position => text == null ? book.cursor % length : book.cursor.clamp(0, length - 1);

  /// Where the chapter's sections start: (sentence number, heading).
  List<(int, String)> get sections => [
    for (final (i, b) in (text?.blocks ?? const <Block>[]).indexed)
      if (b.type == 'heading') (i, b.text),
  ];

  /// Moves forward or back to another sentence.
  void seek(int to) {
    if (link != null || to == position) return;
    store.moveCursor(book, to);
    view = ReaderView.read;
    asking = false;
    _readSentence();
    _arm();
    notifyListeners();
  }

  void _readSentence() {
    final server = live;
    if (server == null) {
      voice.read(sentence, store.prefs.speed);
    } else {
      // The server sends no word timings, so the whole sentence is lit.
      wordsSpoken = sentence.split(' ').length;
      final here = block;
      if (here != null) server.jumpTo(here.id, book.chapter);
    }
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
    _started();
    // Going back from a figure must not make the server explain it again.
    if (next == ReaderView.read && view == ReaderView.explain && live != null) return keepReading();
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
    _started();
    playing = !playing;
    // Play on an answer means "carry on with the book".
    if (view == ReaderView.answer && playing) return show(ReaderView.read);
    if (view == ReaderView.read || live != null) playing ? voice.resume() : voice.pause();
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
    if (link != null) return;
    store.remember(
      MemoryItem(
        kind: MemoryKind.missed,
        text: sentence,
        note: 'You skipped this in ${book.title}.',
        tag: 'Skipped',
      ),
    );
    final server = live;
    if (server == null) {
      store.moveCursor(book, book.cursor + 1);
      repeat();
      return;
    }
    // The server moves on and says where it went.
    playing = true;
    view = ReaderView.read;
    server.skip();
    notifyListeners();
  }

  /// Leaves a figure or code sample and reads on after it.
  void keepReading() {
    final blocks = text!.blocks;
    if (book.cursor + 1 < blocks.length) store.moveCursor(book, book.cursor + 1);
    repeat();
  }

  /// Opens another of the server book's chapters.
  Future<void> openChapter(int index) async {
    final server = store.api;
    if (server == null) return;
    try {
      final next = await server.chapter(book.id, index);
      if (_disposed) return;
      text = next;
      book.chapter = index;
      _inStep = false;
      store.moveCursor(book, 0);
      repeat();
    } on Object {
      if (!_disposed) onNotice?.call('Could not open that chapter');
    }
  }

  bool get muted => live?.muted ?? false;

  void toggleMute() {
    live?.muted = !muted;
    notifyListeners();
  }

  void listen() {
    if (link != null) return;
    // Asking something means wanting to be heard.
    live?.muted = false;
    if (live == null) {
      show(ReaderView.listen);
    } else {
      // The server pauses itself; a separate pause would flash the reading screen.
      view = ReaderView.listen;
      _arm();
      notifyListeners();
    }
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
    final server = live;
    if (server != null) {
      // Taken up from the next sentence, without restarting this one.
      server.applySettings(store.prefs);
    } else if (view == ReaderView.read) {
      _readSentence();
    }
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
      case PhaseChanged(:final phase):
        _onPhase(phase);
      case Moved(:final blockId, :final chapter, :final unreadable):
        _onMoved(blockId, chapter, unreadable);
      case Highlighted():
        highlight = event;
      case LanguageSet(:final tag, :final message):
        store.updatePrefs((p) => p.language = tag);
        onNotice?.call(message);
      // Only the quiz screen asks questions.
      case QuizAsked():
        return;
      // Only the quiz screen asks for grades.
      case QuizGraded():
        return;
      case Levels(:final model):
        levels.value = event;
        if (!starting || model <= 0) return;
        _started();
      case Link(:final state):
        // The banner says what is wrong.
        if (state != LinkState.up) _started();
        _onLink(state);
      case SettingSet(:final change, :final message):
        store.updatePrefs(change);
        onNotice?.call(message);
      case Notice(:final message):
        onNotice?.call(message);
      case Remembered(:final kind, text: final line, :final note):
        final missed = kind == MemoryKind.missed;
        store.remember(MemoryItem(kind: kind, text: line, note: note, tag: missed ? 'Check-in' : ''));
        if (missed) onNotice?.call('Added to Missed');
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

  /// A new call starts from nothing, so it is told the settings and the place again.
  void _onLink(LinkState state) {
    link = state == LinkState.up ? null : state;
    // A question being asked cannot be carried over.
    if (view == ReaderView.listen) view = ReaderView.read;
    if (state != LinkState.up) return;
    _inStep = false;
    highlight = null;
    live?.applySettings(store.prefs);
    _readSentence();
  }

  /// The server changes what is on screen. An answer stays up until its own timer ends.
  void _onPhase(Phase phase) {
    asking = phase == Phase.recall;
    // Anything but plain reading has its own screen or means there is nothing to wait for.
    if (phase != Phase.reading) _started();
    switch (phase) {
      case Phase.reading:
        playing = true;
        highlight = null;
        // The book is being read again, so leave what was over it. A screen reader keeps the answer.
        if (!(view == ReaderView.answer && screenReader)) view = ReaderView.read;
      case Phase.explaining:
        playing = true;
        view = ReaderView.explain;
      case Phase.listening:
        playing = true;
        view = ReaderView.listen;
      case Phase.paused:
        playing = false;
        if (view == ReaderView.listen) view = ReaderView.read;
      case Phase.recall:
        if (view == ReaderView.explain || view == ReaderView.listen) view = ReaderView.read;
      case Phase.followup:
        break;
    }
    _arm();
  }

  void _onMoved(String blockId, int chapter, bool unreadable) {
    if (!_inStep) {
      if (chapter != book.chapter || (text?.indexOf(blockId) ?? -1) < 0) return;
      _inStep = true;
      // The server is on our paragraph, so its voice follows in a moment.
      if (starting) {
        chime();
        _giveUpAfter(8);
      }
    }
    if (chapter != book.chapter) {
      // Asked for by voice. Load it, then the next report finds its place.
      book.chapter = chapter;
      _loadChapter(chapter, blockId);
      return;
    }
    final at = text?.indexOf(blockId) ?? -1;
    if (at < 0) return;
    if (at != book.cursor) store.moveCursor(book, at);
    wordsSpoken = sentence.split(' ').length;
    if (unreadable) {
      store.remember(
        MemoryItem(
          kind: MemoryKind.missed,
          text: sentence,
          note: 'Too unclear to read in ${book.title}.',
          tag: 'Unreadable',
        ),
      );
    }
  }

  Future<void> _loadChapter(int index, String blockId) async {
    try {
      final next = await store.api!.chapter(book.id, index);
      if (_disposed || book.chapter != index) return;
      text = next;
      _onMoved(blockId, index, false);
      notifyListeners();
    } on Object {
      if (!_disposed) onNotice?.call('Could not load the new chapter');
    }
  }

  var _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _autoReturn?.cancel();
    _startLimit?.cancel();
    _sub.cancel();
    voice.dispose();
    levels.dispose();
    super.dispose();
  }
}
