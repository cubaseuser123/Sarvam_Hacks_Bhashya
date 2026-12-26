// Names and enum values follow the backend's models so the sync later is a straight mapping.

enum Mastery { untested, solid, shaky, revisit }

/// The reading speeds on offer. The backend still takes only slow, normal and fast.
const speeds = [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0];

enum Mode { normal, busy }

/// zoom0 = overview, zoom1 = step by step.
enum Depth { zoom0, zoom1 }

enum MemoryKind { saved, question, missed }

/// The colour sets on offer; the first is the default.
enum Colours { wood, royal, peacock, saffron }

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
  /// The name shown on Home and Profile. There are no accounts yet.
  String name = 'User';

  bool saveAlways = false;

  Colours colours = Colours.wood;

  /// The night version of [Colours.wood].
  bool dark = false;
  Mode mode = Mode.normal;
  double speed = 1;
  Depth depth = Depth.zoom0;

  /// en-IN, hi-IN or hi-Latn (Hinglish).
  String language = 'en-IN';

  Map<String, Object> toJson() => {
    'name': name,
    'save_always': saveAlways,
    'theme': colours.name,
    'dark': dark,
    'mode': mode.name,
    'speed': speed,
    'depth': depth.name,
    'language': language,
  };

  static Prefs fromJson(Map<String, dynamic> j) => Prefs()
    ..name = j['name'] as String? ?? 'User'
    ..saveAlways = j['save_always'] as bool
    // A new key, so phones holding an earlier build's choice move to the new default once.
    ..colours = Colours.values.asNameMap()[j['theme']] ?? Colours.wood
    ..dark = j['dark'] as bool? ?? false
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
    ..language = j['language'] as String;
}
