// Sample content from the approved design. It stands in until the backend sends real books.

import 'models.dart';

const pipeline = ['Upload', 'Parse', 'Explain', 'Voice'];
const pipelineSteps = [
  'A file, a link or a share arrives.',
  'The page is read in order and figures are cropped.',
  'Only here may the AI reword anything.',
  'The result is spoken, and you can cut in.',
];

const sentences = [
  'So the first real stage is not voice. It is layout understanding.',
  'A heading, a caption and a footnote each have to be read differently.',
  'Get the order wrong and the listener loses the argument.',
  'The figure on this page shows how a book travels from file to voice.',
];
const previousSentence = 'A page can carry a chart, a caption, a footnote and a code sample.';

const code = '''for (final block in chapter.blocks) {
  if (block.isVerbatim) {
    narrator.stream(block, voiceA);
  } else {
    narrator.pauseAt(block);
    explain(block, voiceB);
  }
}''';

const chapters = [
  ('1. Why books break', 'Done'),
  ('2. Ingestion is the hard part', '40%'),
  ('3. Voices that wait', 'Not started'),
  ('4. Making it stick', 'Not started'),
];

const pipelineAnchor = 'Figure 2.1, the ingestion pipeline';

List<Book> sampleBooks() => [
  Book(
    id: 'systems',
    title: 'How Systems Hold Up',
    detail: 'Chapter 2, ingestion is the hard part',
    progress: .4,
    sample: true,
  ),
  Book(id: 'sochne', title: 'The Art of Thinking', detail: 'PDF, pages missing', progress: .62, sample: true),
  Book(id: 'sleep', title: 'Why Sleep Sets Memory', detail: 'Web article', progress: .15, sample: true),
  Book(id: 'failure', title: 'Designing for Failure', detail: 'EPUB', progress: .81, sample: true),
];

List<MemoryItem> sampleMemory() {
  MemoryItem saved(String text, String note, Mastery m) =>
      MemoryItem(kind: MemoryKind.saved, text: text, note: note, tag: '', mastery: m);
  MemoryItem question(String text, String note, String tag) =>
      MemoryItem(kind: MemoryKind.question, text: text, note: note, tag: tag);
  MemoryItem missed(String text, String note, String tag) =>
      MemoryItem(kind: MemoryKind.missed, text: text, note: note, tag: tag);
  return [
    saved(
      'Stage one takes whatever arrives: a file, a link, or a share.',
      'useful for system design',
      Mastery.untested,
    ),
    saved(pipelineAnchor, 'they ask this in interviews', Mastery.shaky),
    saved('Only the third stage may reword the author.', 'this is the whole idea', Mastery.solid),
    saved('Listening back helps you remember longer.', 'want to hear this again', Mastery.revisit),
    question(
      'Why may only the third stage rewrite?',
      "Because the author's words are the product.",
      'From book',
    ),
    question('What is the fastest TTS latency now?', 'Checked outside the book.', 'Web'),
    missed('Figure 2.4 axis labels', 'Too blurry to read, so nothing was guessed.', 'Unreadable'),
    missed('The Art of Thinking, pages 97 to 120', 'A paywall stopped the import.', 'Partial'),
    missed('Chapter 3 bibliography', 'You said “skip this part”.', 'Skipped'),
  ];
}
