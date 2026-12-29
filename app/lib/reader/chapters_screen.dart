import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets.dart';

/// One choice in the list: a whole chapter, or one headed part of the only chapter.
typedef Part = ({String title, int chapter, int start, int? end});

/// The parts of a chapter, split at its headings. A heading with nothing under it joins
/// the next, and one that keeps coming back is a page header, not a part.
List<Part> partsOf(ChapterText text) {
  final times = <String, int>{};
  for (final b in text.blocks) {
    if (b.type == 'heading') times[b.text] = (times[b.text] ?? 0) + 1;
  }
  final parts = <Part>[];
  String? title;
  var start = 0;
  var body = false;
  for (final (i, b) in text.blocks.indexed) {
    if (b.type != 'heading') {
      body = true;
    } else if (times[b.text]! <= 2) {
      if (body) {
        parts.add((title: title ?? 'Beginning', chapter: text.index, start: start, end: i));
        start = i;
        title = null;
        body = false;
      }
      title ??= b.text;
    }
  }
  parts.add((title: title ?? text.title, chapter: text.index, start: start, end: text.blocks.length));
  return parts;
}

/// The blocks the server marks as read; it passes over citations and tables without a mark.
bool _counts(Block b) => const {'heading', 'prose_sentence', 'diagram', 'code'}.contains(b.type);

/// How much of [blocks] has been read, from 0 to 1.
double readShare(Iterable<Block> blocks) {
  final counted = blocks.where(_counts);
  return counted.isEmpty ? 0 : counted.where((b) => b.seen).length / counted.length;
}

/// Where to play [part] from: where the book was left if that is in it, else its first
/// unread block, else its start.
String? startOf(ChapterText text, Part part) {
  if (text.blocks.isEmpty) return null;
  final end = part.end ?? text.blocks.length;
  final left = text.lastBlockId == null ? -1 : text.indexOf(text.lastBlockId!);
  if (left >= part.start && left < end) return text.lastBlockId;
  final unread = text.blocks.sublist(part.start, end).where((b) => _counts(b) && !b.seen).firstOrNull;
  return (unread ?? text.blocks[part.start]).id;
}

/// Comes between picking a book and hearing it: what is in it, what has been read,
/// and where to start. Nothing plays until something here is tapped.
class ChaptersScreen extends StatefulWidget {
  const ChaptersScreen({
    super.key,
    required this.store,
    required this.book,
    required this.text,
    required this.play,
  });
  final AppStore store;
  final Book book;

  /// The chapter the book was left in.
  final ChapterText text;

  /// Opens the reader, and returns when it is closed.
  final Future<void> Function(Book book, ChapterText text) play;

  @override
  State<ChaptersScreen> createState() => _ChaptersScreenState();
}

class _ChaptersScreenState extends State<ChaptersScreen> {
  late ChapterText _left = widget.text;

  /// Loaded as their rows come into view; a long book is not fetched all at once.
  final _chapters = <int, Future<ChapterText>>{};
  final _summaries = <(int, int), Future<Summary>>{};

  Api get _api => widget.store.api!;

  /// A sync replaces the library's books, so this is looked up each time.
  Book get _book => widget.store.books.where((b) => b.id == widget.book.id).firstOrNull ?? widget.book;

  Future<ChapterText> _chapter(int index) =>
      index == _left.index ? Future.value(_left) : _chapters[index] ??= _api.chapter(widget.book.id, index);

  Future<Summary> _summary(Part part) => _summaries[(part.chapter, part.start)] ??= _api.summary(
    widget.book.id,
    part.chapter,
    start: part.start,
    end: part.end,
    language: widget.store.prefs.language,
  )..ignore();

  /// A book in one chapter is listed by its headings.
  List<Part> get _parts => _left.chapters.length > 1
      ? [for (final (index, title) in _left.chapters) (title: title, chapter: index, start: 0, end: null)]
      : partsOf(_left);

  bool _isLeft(Part part) {
    if (part.chapter != _left.index) return false;
    final at = _left.lastBlockId == null ? 0 : _left.indexOf(_left.lastBlockId!);
    return at < 0 ? part.start == 0 : at >= part.start && (part.end == null || at < part.end!);
  }

  var _busy = false;

  Future<void> _play(Part part) async {
    if (_busy) return;
    _busy = true;
    try {
      final text = await _chapter(part.chapter);
      if (!mounted) return;
      final book = _book;
      await widget.play(book, text.from(startOf(text, part)));
      // What was just heard is now read.
      final fresh = await _api.chapter(book.id, book.chapter);
      await widget.store.sync();
      if (!mounted) return;
      setState(() {
        _left = fresh;
        _chapters.clear();
      });
    } on Object {
      _chapters.remove(part.chapter);
      if (mounted) say(context, 'Cannot reach the server');
    } finally {
      _busy = false;
    }
  }

  void _summarise(Part part) {
    final pal = widget.store.pal;
    showAppSheet(
      context,
      widget.store,
      part.title,
      (sheet) => StatefulBuilder(
        builder: (context, redraw) => FutureBuilder<Summary>(
          future: _summary(part),
          builder: (context, snapshot) {
            final waiting = snapshot.connectionState != ConnectionState.done;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                if (waiting)
                  Text('Writing the summary...', style: txt(16))
                else if (snapshot.hasError) ...[
                  Text('Could not get a summary.', style: txt(16)),
                  Btn.pill(
                    'Try again',
                    color: pal.soft,
                    fg: pal.ink,
                    onTap: () => redraw(() => _summaries.remove((part.chapter, part.start))),
                  ),
                ] else
                  Text(snapshot.data!.long, style: txt(18, height: 1.4)),
                Btn.cta(
                  'Play this',
                  icon: Ph.play,
                  color: pal.ink,
                  fg: pal.paper,
                  onTap: () {
                    Navigator.pop(sheet);
                    _play(part);
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final pal = widget.store.pal;
        final book = _book;
        final parts = _parts;
        final here = parts.where(_isLeft).firstOrNull ?? parts.first;
        final started = book.progress > 0;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: pal.overPaper,
          child: Scaffold(
            backgroundColor: pal.paper,
            body: DefaultTextStyle(
              style: txt(16, color: pal.ink),
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Row(
                        spacing: 8,
                        children: [
                          Btn.icon(
                            Ph.arrowLeft,
                            label: 'Back',
                            fg: pal.ink,
                            onTap: () => Navigator.pop(context),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  book.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: txt(22, weight: 800, height: 1.1),
                                ),
                                Text('${(book.progress * 100).round()}% read', style: txt(13)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        itemCount: parts.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, i) => _row(pal, parts[i], parts[i] == here),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: Btn.cta(
                        started ? 'Resume' : 'Start',
                        icon: Ph.play,
                        color: pal.ink,
                        fg: pal.paper,
                        onTap: () => _play(here),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _row(Palette pal, Part part, bool here) {
    return FutureBuilder<ChapterText>(
      key: ValueKey((part.chapter, part.start)),
      future: _chapter(part.chapter),
      builder: (context, snapshot) {
        final text = snapshot.data;
        final blocks = text?.blocks.sublist(part.start, part.end) ?? const <Block>[];
        // The server marks a few blocks late or not at all, so nearly all counts as all.
        final share = readShare(blocks);
        final done = share >= .98;
        final status = text == null
            ? ''
            : done
            ? 'Done'
            : share == 0
            ? 'Not started'
            : '${(share * 100).round()}% read';
        final opening = blocks.where((b) => b.type == 'prose_sentence').firstOrNull?.text ?? '';
        return Container(
          decoration: BoxDecoration(
            color: pal.soft,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: here ? pal.a : pal.soft, width: 2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () => _play(part),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 4,
                      children: [
                        Text(part.title, style: txt(17, weight: 800, height: 1.2)),
                        // The book's own first line, until the server's one line about it arrives.
                        if (text != null)
                          FutureBuilder<Summary>(
                            future: _summary(part),
                            builder: (context, summary) => Text(
                              summary.data?.short ?? opening,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: txt(14, height: 1.3),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
                child: Row(
                  spacing: 6,
                  children: [
                    if (done) Icon(Ph.check, size: 16, color: pal.a),
                    Expanded(
                      child: Text(
                        here && status.isNotEmpty ? '$status · You are here' : status,
                        style: txt(13, weight: 700, color: done ? pal.a : pal.ink),
                      ),
                    ),
                    Btn.pill('Summary', color: pal.paper, fg: pal.ink, onTap: () => _summarise(part)),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
