import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets.dart';
import 'add_sheet.dart';

/// A book keeps its cover colour wherever it is shown.
Color coverColor(AppStore store, Book book) {
  final pal = store.pal;
  final colors = [pal.c, pal.d, pal.b, pal.e];
  return colors[store.books.indexOf(book) % colors.length];
}

Future<void> confirmRemove(BuildContext context, AppStore store, Book book) async {
  final pal = store.pal;
  final yes = await showDialog<bool>(
    context: context,
    barrierColor: pal.deep.withValues(alpha: .7),
    builder: (context) => AppDialog(
      pal: pal,
      title: 'Remove this book?',
      body: Text(book.title, style: txt(18)),
      actions: [
        Btn.pill('Keep', color: pal.soft, fg: pal.ink, onTap: () => Navigator.pop(context, false)),
        Btn.pill('Remove', color: pal.a, fg: pal.on(pal.a), onTap: () => Navigator.pop(context, true)),
      ],
    ),
  );
  if (yes == true) store.removeBook(book);
}

/// An upright book: a spine crease, the diamond edge, and the title at the foot.
class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.book,
    required this.color,
    required this.fg,
    this.onTap,
    this.onLongPress,
    this.percentOnly = false,
  });
  final Book book;
  final bool percentOnly;
  final Color color, fg;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    return Btn(
      radius: 20,
      color: color,
      fg: fg,
      padding: EdgeInsets.zero,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: 10,
            top: 0,
            bottom: 0,
            width: 2,
            child: ColoredBox(color: fg.withValues(alpha: .18)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DiamondEdge(color: fg.withValues(alpha: .35)),
                const Spacer(),
                Text(
                  book.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: txt(18, weight: 800, height: 1.1),
                ),
                const SizedBox(height: 4),
                Text(
                  book.sample
                      ? '${(book.progress * 100).round()}%${percentOnly ? '' : ' read'}'
                      : 'Not ready yet',
                  maxLines: 1,
                  style: txt(13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown on Home and Library when there is no book at all.
class EmptyLibrary extends StatelessWidget {
  const EmptyLibrary({super.key, required this.store, required this.openBook});
  final AppStore store;
  final ValueChanged<Book> openBook;

  @override
  Widget build(BuildContext context) {
    final pal = store.pal;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: ColoredBox(
        color: pal.dark ? pal.paper : pal.a,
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
                Btn.cta(
                  'Add a book',
                  icon: Ph.plus,
                  color: pal.c,
                  fg: pal.on(pal.c),
                  onTap: () => showAddSheet(context, store, openBook),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Every book, two covers to a row, and the way to add one.
class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key, required this.store, required this.openBook});
  final AppStore store;
  final ValueChanged<Book> openBook;

  @override
  Widget build(BuildContext context) {
    if (store.books.isEmpty) return EmptyLibrary(store: store, openBook: openBook);
    final pal = store.pal;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: pal.overPaper,
      child: ColoredBox(
        color: pal.paper,
        child: DefaultTextStyle(
          style: txt(16, color: pal.ink),
          child: SafeArea(
            bottom: false,
            child: CustomScrollView(
              // Keeps the scroll position while another tab is on screen.
              key: const PageStorageKey('library'),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 16, 16),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      children: [
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text('Library', style: txt(62, weight: 800, height: .92, spacing: -1.86)),
                          ),
                        ),
                        Btn.icon(
                          Ph.plus,
                          label: 'Add a book',
                          color: pal.a,
                          fg: pal.on(pal.a),
                          size: 56,
                          onTap: () => showAddSheet(context, store, openBook),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverGrid.count(
                    crossAxisCount: 2,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: .74,
                    children: [
                      for (final book in store.books)
                        BookCover(
                          book: book,
                          color: coverColor(store, book),
                          fg: pal.on(coverColor(store, book)),
                          onTap: () => openBook(book),
                          onLongPress: () => confirmRemove(context, store, book),
                        ),
                    ],
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverToBoxAdapter(
                    child: Text('Hold a book to remove it.', textAlign: TextAlign.center, style: txt(13)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
