import 'dart:math' as math;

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
  final colors = pal.covers ?? [pal.c, pal.d, pal.b, pal.e];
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

/// An upright book with a spine crease. The title is at the foot, or at the top when [compact].
class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.book,
    required this.color,
    required this.fg,
    this.onTap,
    this.onLongPress,
    this.percentOnly = false,
    this.compact = false,
  });
  static const radius = 6.0;
  final Book book;
  final bool percentOnly, compact;
  final Color color, fg;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final title = Text(
      book.title,
      maxLines: compact ? 4 : 3,
      overflow: TextOverflow.ellipsis,
      style: txt(compact ? 13 : 18, weight: 800, height: 1.15),
    );
    return Btn(
      radius: radius,
      color: color,
      fg: fg,
      padding: EdgeInsets.zero,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: compact ? 6 : 10,
            top: 0,
            bottom: 0,
            width: 2,
            child: ColoredBox(color: fg.withValues(alpha: .18)),
          ),
          Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(12, 10, 4, 8)
                : const EdgeInsets.fromLTRB(20, 14, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (compact) Expanded(child: title) else ...[const Spacer(), title],
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    book.sample
                        ? '${(book.progress * 100).round()}%${percentOnly ? '' : ' read'}'
                        : 'Not ready yet',
                    maxLines: 1,
                    style: txt(13),
                  ),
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

/// One level of the bookcase: the books, the two side walls and the plank they stand on.
class _ShelfRow extends StatelessWidget {
  const _ShelfRow({required this.books, required this.columns, required this.top, required this.dim});
  final List<Widget> books;
  final int columns;

  /// The first level also draws the top rail.
  final bool top;

  /// Shades the timber on a dark page.
  final bool dim;

  Color _tone(Color timber) => dim ? Color.lerp(timber, Colors.black, .3)! : timber;

  static const _wood = Color(0xFFA9713F);
  static const _light = Color(0xFFCB955C);
  static const _shade = Color(0xFF75492A);
  static const _back = Color(0xFF93603A);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          color: _tone(_wood),
          padding: EdgeInsets.fromLTRB(8, top ? 10 : 0, 8, 0),
          child: DecoratedBox(
            // Darker just under the plank above.
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [_tone(_shade), _tone(_back)],
                stops: [0, .3],
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 18, 10, 0),
              child: Row(
                spacing: 10,
                children: [
                  for (var i = 0; i < columns; i++)
                    Expanded(child: AspectRatio(aspectRatio: .66, child: i < books.length ? books[i] : null)),
                ],
              ),
            ),
          ),
        ),
        Container(
          height: 14,
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.all(Radius.circular(2)),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [_tone(_light), _tone(_light), _tone(_shade)],
              stops: [0, .45, 1],
            ),
          ),
        ),
      ],
    );
  }
}

/// Every book standing on a wooden shelf, and the way to add one.
class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key, required this.store, required this.openBook});
  final AppStore store;
  final ValueChanged<Book> openBook;

  @override
  Widget build(BuildContext context) {
    if (store.books.isEmpty) return EmptyLibrary(store: store, openBook: openBook);
    final pal = store.pal;
    // Two to a level when the screen is narrow for its text size.
    final narrow = MediaQuery.sizeOf(context).width / MediaQuery.textScalerOf(context).scale(1) < 350;
    final columns = narrow ? 2 : 3;
    // Empty levels stay, so a few books still sit in a bookcase.
    final levels = math.max(3, (store.books.length / columns).ceil());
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
                  sliver: SliverList.builder(
                    itemCount: levels,
                    itemBuilder: (context, level) => _ShelfRow(
                      top: level == 0,
                      dim: pal.dark,
                      columns: columns,
                      books: [
                        for (final book in store.books.skip(level * columns).take(columns))
                          DecoratedBox(
                            decoration: const BoxDecoration(
                              boxShadow: [
                                BoxShadow(color: Color(0x73301A0A), blurRadius: 8, offset: Offset(3, 1)),
                              ],
                            ),
                            child: BookCover(
                              book: book,
                              compact: true,
                              percentOnly: true,
                              color: coverColor(store, book),
                              fg: pal.on(coverColor(store, book)),
                              onTap: () => openBook(book),
                              onLongPress: () => confirmRemove(context, store, book),
                            ),
                          ),
                      ],
                    ),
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
