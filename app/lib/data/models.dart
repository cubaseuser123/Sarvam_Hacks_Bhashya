// Names and enum values follow the backend's models so the sync later is a straight mapping.

enum Mastery { untested, solid, shaky, revisit }

enum Pace { slow, normal, fast }

enum Mode { normal, busy }

/// zoom0 = overview, zoom1 = step by step.
enum Depth { zoom0, zoom1 }

enum MemoryKind { saved, question, missed }

class Book {
  Book({
    required this.id,
    required this.title,
    required this.detail,
    this.progress = 0,
    this.cursor = 0,
    this.sample = false,
  });

  final String id, title, detail;
  double progress;

  /// Index of the sentence being read.
  int cursor;

  /// Sample books have text to read; added files wait for the backend.
  final bool sample;

  Map<String, Object> toJson() => {
    'id': id,
    'title': title,
    'detail': detail,
    'progress': progress,
    'cursor': cursor,
    'sample': sample,
  };

  factory Book.fromJson(Map<String, dynamic> j) => Book(
    id: j['id'] as String,
    title: j['title'] as String,
    detail: j['detail'] as String,
    progress: (j['progress'] as num).toDouble(),
    cursor: j['cursor'] as int,
    sample: j['sample'] as bool,
  );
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

class Prefs {
  bool saveAlways = false;

  /// Colour set: saffron, or peacock when true.
  bool peacock = false;
  Mode mode = Mode.normal;
  Pace pace = Pace.normal;
  Depth depth = Depth.zoom0;

  /// en-IN, hi-IN or hi-Latn (Hinglish).
  String language = 'en-IN';

  Map<String, Object> toJson() => {
    'save_always': saveAlways,
    'peacock': peacock,
    'mode': mode.name,
    'pace': pace.name,
    'depth': depth.name,
    'language': language,
  };

  static Prefs fromJson(Map<String, dynamic> j) => Prefs()
    ..saveAlways = j['save_always'] as bool
    // Missing in data saved by earlier builds.
    ..peacock = j['peacock'] as bool? ?? false
    ..mode = Mode.values.byName(j['mode'] as String)
    ..pace = Pace.values.byName(j['pace'] as String)
    ..depth = Depth.values.byName(j['depth'] as String)
    ..language = j['language'] as String;
}
