// Names and enum values follow the backend's models so the sync later is a straight mapping.

enum Mastery { untested, solid, shaky, revisit }

/// The reading speeds on offer. The backend still takes only slow, normal and fast.
const speeds = [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0];

enum Mode { normal, busy }

/// zoom0 = overview, zoom1 = step by step.
enum Depth { zoom0, zoom1 }

enum MemoryKind { saved, question, missed }

/// The colour sets on offer; the first is the default.
enum Colours { light, dark }

/// The reading languages on offer, by name. A saved tag outside these was chosen by voice.
const languages = {'English': 'en-IN', 'Hindi': 'hi-IN', 'Marathi': 'mr-IN', 'Hinglish': 'hi-Latn'};

/// The server's voices: the styles of each pack, its default first.
const voiceStyles = {
  'male': ['auto', 'dramatic', 'story', 'clear'],
  'female': ['auto', 'dramatic', 'story', 'clear'],
};

/// One piece of a chapter from the server: a sentence, a heading, a figure or a code sample.
class Block {
  const Block(
    this.id,
    this.type,
    this.text, {
    this.explanation,
    this.code,
    this.image,
    this.steps = const {},
    this.seen = false,
  });
  final String id, type, text;

  /// The server has read, explained or skipped it.
  final bool seen;

  /// What the AI says about a figure or code sample.
  final String? explanation, code;

  /// The figure's picture, as a path on the server.
  final String? image;

  /// The words for each highlighted region of a figure.
  final Map<String, String> steps;

  factory Block.fromJson(Map<String, dynamic> j) {
    final figure = j['diagram_spec'] as Map<String, dynamic>?;
    final code = j['code_spec'] as Map<String, dynamic>?;
    return Block(
      j['block_id'] as String,
      j['type'] as String,
      j['raw_text'] as String? ?? '',
      explanation: (figure?['zoom0_text'] ?? code?['purpose_explanation']) as String?,
      code: code?['raw_code'] as String?,
      image: j['asset_url'] as String?,
      seen: (j['block_status'] as String? ?? 'unread') != 'unread',
      steps: {
        for (final s in (figure?['zoom1_steps'] as List? ?? const []).cast<Map<String, dynamic>>())
          s['region_id'] as String: s['text'] as String,
      },
    );
  }
}

/// A chapter opened from the server, with the list of the book's chapters.
class ChapterText {
  const ChapterText({
    required this.index,
    required this.title,
    required this.blocks,
    required this.chapters,
    this.lastBlockId,
  });
  final int index;
  final String title;
  final List<Block> blocks;

  /// (chapter number, title).
  final List<(int, String)> chapters;
  final String? lastBlockId;

  int indexOf(String blockId) => blocks.indexWhere((b) => b.id == blockId);

  /// The same chapter, to be opened at another block.
  ChapterText from(String? blockId) =>
      ChapterText(index: index, title: title, blocks: blocks, chapters: chapters, lastBlockId: blockId);
}

/// One line and a few sentences about a chapter or a part of it, as the server writes them.
typedef Summary = ({String short, String long});

/// The server's reason for a failed import is a raw error; this is what it means to a reader.
String importProblem(String raw) {
  final text = raw.toLowerCase();
  if (text.contains("'401 ") || text.contains("'403 ")) return 'That site does not allow importing';
  if (text.contains("'404 ")) return 'That page was not found';
  if (text.contains('max_page_limit')) return 'That PDF has too many pages';
  if (text.contains('timeout') || text.contains('timed out')) return 'Reading it took too long';
  if (text.contains('429') || text.contains('quota') || text.contains('credit')) {
    return 'The server cannot read more files right now';
  }
  return 'This could not be imported';
}

class Book {
  Book({
    required this.id,
    required this.title,
    required this.detail,
    this.progress = 0,
    this.cursor = 0,
    this.sample = false,
    this.remote = false,
    this.ready = true,
    this.failed = false,
    this.chapter = 1,
  });

  final String id, title, detail;
  double progress;

  /// Index of the sentence being read.
  int cursor;

  /// Sample books have text to read; files added without a server wait for one.
  final bool sample;

  /// A book on the server, which may still be preparing it.
  final bool remote, ready;

  /// The server's current chapter.
  int chapter;

  bool get readable => sample || remote && ready;

  /// The server could not import it; [detail] says why.
  final bool failed;

  Map<String, Object> toJson() => {
    'id': id,
    'title': title,
    'detail': detail,
    'progress': progress,
    'cursor': cursor,
    'sample': sample,
    'remote': remote,
    'ready': ready,
    'failed': failed,
    'chapter': chapter,
  };

  factory Book.fromJson(Map<String, dynamic> j) => Book(
    id: j['id'] as String,
    title: j['title'] as String,
    detail: j['detail'] as String,
    progress: (j['progress'] as num).toDouble(),
    cursor: j['cursor'] as int,
    sample: j['sample'] as bool,
    remote: j['remote'] as bool? ?? false,
    ready: j['ready'] as bool? ?? true,
    failed: j['failed'] as bool? ?? false,
    chapter: j['chapter'] as int? ?? 1,
  );

  /// A book card from GET /api/books.
  factory Book.fromServer(Map<String, dynamic> j) {
    final ready = j['status'] == 'ready';
    final failed = j['status'] == 'failed';
    final chapter = j['current_chapter_idx'] as int? ?? 1;
    return Book(
      id: j['book_id'] as String,
      title: j['title'] as String,
      detail: failed
          ? importProblem(j['prep_message'] as String? ?? '')
          : (ready && j['completeness'] == 'complete' ? j['author'] : j['prep_message']) as String? ?? '',
      progress: ((j['progress_pct'] as num? ?? 0) / 100).clamp(0, 1).toDouble(),
      remote: true,
      ready: ready,
      failed: failed,
      chapter: chapter < 1 ? 1 : chapter,
    );
  }
}

class MemoryItem {
  MemoryItem({
    required this.kind,
    required this.text,
    required this.note,
    required this.tag,
    this.mastery = Mastery.untested,
  });

  final MemoryKind kind;
  final String text, note;

  /// Card label for questions and missed items; saved items show their mastery.
  final String tag;
  Mastery mastery;

  String get label => kind != MemoryKind.saved
      ? tag
      : switch (mastery) {
          Mastery.untested => 'Not tested',
          Mastery.solid => 'Solid',
          Mastery.shaky => 'Shaky',
          Mastery.revisit => 'Revisit',
        };

  Map<String, Object> toJson() => {
    'kind': kind.name,
    'text': text,
    'note': note,
    'tag': tag,
    'mastery': mastery.name,
  };

  factory MemoryItem.fromJson(Map<String, dynamic> j) => MemoryItem(
    kind: MemoryKind.values.byName(j['kind'] as String),
    text: j['text'] as String,
    note: j['note'] as String,
    tag: j['tag'] as String,
    mastery: Mastery.values.byName(j['mastery'] as String),
  );
}

/// The hosted server, carried by a shared build: `--dart-define=SERVER=https://...`.
/// Empty in a build for development, where the address is typed in Profile.
const builtServer = String.fromEnvironment('SERVER');

class Prefs {
  /// The name shown on Home and Profile. There are no accounts yet.
  String name = 'User';

  Colours colours = Colours.light;
  Mode mode = Mode.normal;
  double speed = 1;
  Depth depth = Depth.zoom0;

  /// One of [languages].
  String language = 'en-IN';

  /// The server's address. Empty means the sample books, with no sound.
  String server = builtServer;

  String voicePack = 'female';
  String voiceStyle = 'auto';
  String voicePitch = 'normal';

  /// The first-run tour has been seen or skipped.
  bool toured = false;

  Map<String, Object> toJson() => {
    'name': name,
    'theme': colours.name,
    'mode': mode.name,
    'speed': speed,
    'depth': depth.name,
    'language': language,
    'server': server,
    'voice_pack': voicePack,
    'voice_style': voiceStyle,
    'voice_pitch': voicePitch,
    'toured': toured,
  };

  static Prefs fromJson(Map<String, dynamic> j) => Prefs()
    ..toured = j['toured'] == true
    ..name = j['name'] as String? ?? 'User'
    // Earlier builds saved the colour sets' own names: 'royal' was the dark one.
    ..colours = const ['dark', 'royal'].contains(j['theme']) ? Colours.dark : Colours.light
    ..mode = Mode.values.byName(j['mode'] as String)
    // Earlier builds saved a named pace.
    ..speed =
        (j['speed'] as num?)?.toDouble() ??
        switch (j['pace']) {
          'slow' => .75,
          'fast' => 1.25,
          _ => 1,
        }
    ..depth = Depth.values.byName(j['depth'] as String)
    ..language = j['language'] as String
    // A built-in address wins, or an old typed one would stick with no way to change it.
    ..server = builtServer.isNotEmpty ? builtServer : j['server'] as String? ?? ''
    ..voicePack = j['voice_pack'] as String? ?? 'female'
    // A style saved by an earlier build may no longer exist. Builds that saved 'save_always' also
    // chose Dramatic for everyone, before there was Auto.
    ..voiceStyle =
        voiceStyles['male']!.contains(j['voice_style']) &&
            !(j.containsKey('save_always') && j['voice_style'] == 'dramatic')
        ? j['voice_style'] as String
        : 'auto'
    ..voicePitch = j['voice_pitch'] as String? ?? 'normal';
}
