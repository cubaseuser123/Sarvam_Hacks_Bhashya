import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets.dart';
import 'add_sheet.dart';

class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key, required this.store, required this.openBook});
  final AppStore store;
  final ValueChanged<Book> openBook;

  void _add(BuildContext context) => showAddSheet(context, store, openBook);

  Future<void> _remove(BuildContext context, Book book) async {
    final pal = store.pal;
    final yes = await showDialog<bool>(
      context: context,
      barrierColor: pal.ink.withValues(alpha: .6),
      builder: (context) => AppDialog(
        pal: pal,
        title: 'Remove this book?',
        body: Text(book.title, style: txt(18)),
        actions: [
          Btn.pill('Keep', color: pal.soft, fg: pal.ink, onTap: () => Navigator.pop(context, false)),
          Btn.pill('Remove', color: pal.a, fg: Palette.onA, onTap: () => Navigator.pop(context, true)),
        ],
      ),
    );
    if (yes == true) store.removeBook(book);
  }

  @override
  Widget build(BuildContext context) {
    final current = store.current;
    return current == null ? _empty(context) : _books(context, current);
  }

  Widget _empty(BuildContext context) {
    final pal = store.pal;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: ColoredBox(
        color: pal.a,
        child: DefaultTextStyle(
          style: txt(16, color: Palette.onA),
          child: SafeArea(
            bottom: false,
            child: Fill(
              main: MainAxisAlignment.end,
              spacing: 18,
              children: [
                Text('Nothing to read yet', style: txt(62, weight: 800, height: .92, spacing: -1.86)),
                Text('Add a book to start listening.', style: txt(20)),
                Btn.cta('Add a book', icon: Ph.plus, color: pal.c, fg: pal.ink, onTap: () => _add(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _books(BuildContext context, Book current) {
    final pal = store.pal;
    final others = [
      for (final b in store.books)
        if (b != current) b,
    ];
    final colors = [pal.c, pal.d, pal.b, pal.e];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: ColoredBox(
        color: pal.paper,
        child: ListView(
          // Keeps the scroll position while the other tab is on screen.
          key: const PageStorageKey('library'),
          padding: EdgeInsets.zero,
          children: [
            Container(
              padding: EdgeInsets.fromLTRB(24, MediaQuery.paddingOf(context).top + 16, 24, 12),
              decoration: BoxDecoration(
                color: pal.a,
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(44)),
              ),
              child: DefaultTextStyle(
                style: txt(16, color: Palette.onA),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('Bhashya', style: txt(26, weight: 800))),
                        Btn.icon(
                          Ph.plus,
                          label: 'Add a book',
                          color: pal.c,
                          fg: pal.ink,
                          onTap: () => _add(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    GestureDetector(
                      onLongPress: () => _remove(context, current),
                      child: Text(
                        current.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: txt(
                          current.title.length > 30 ? 30 : 42,
                          weight: 800,
                          height: .98,
                          spacing: -.8,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(current.detail),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(7),
                        child: LinearProgressIndicator(
                          value: current.progress,
                          minHeight: 14,
                          color: pal.c,
                          backgroundColor: Colors.white.withValues(alpha: .25),
                          semanticsLabel: 'Reading progress',
                        ),
                      ),
                    ),
                    Btn.cta(
                      current.sample ? 'Resume' : 'Not ready yet',
                      icon: current.sample ? Ph.play : null,
                      size: 24,
                      color: Colors.white,
                      fg: pal.ink,
                      onTap: () => openBook(current),
                    ),
                    const SizedBox(height: 14),
                    const DiamondEdge(bleed: 8),
                  ],
                ),
              ),
            ),
            for (final (i, book) in others.indexed)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Btn(
                  radius: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                  align: Alignment.centerLeft,
                  color: colors[i % colors.length],
                  fg: pal.ink,
                  onTap: () => openBook(book),
                  onLongPress: () => _remove(context, book),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(book.title, style: txt(28, weight: 800, height: 1.1)),
                      Text(
                        book.sample ? '${book.detail}, ${(book.progress * 100).round()}% read' : book.detail,
                        style: txt(16),
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Hold a book to remove it.',
                textAlign: TextAlign.center,
                style: txt(13, color: pal.ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
