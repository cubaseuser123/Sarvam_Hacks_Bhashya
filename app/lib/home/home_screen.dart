import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../library/library_screen.dart';
import '../profile/profile_screen.dart';
import '../theme.dart';
import '../widgets.dart';

/// The front screen: a greeting, the book in hand, and what was read before it.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.store, required this.openBook, required this.onLibrary});
  final AppStore store;
  final ValueChanged<Book> openBook;
  final VoidCallback onLibrary;

  @override
  Widget build(BuildContext context) {
    final current = store.current;
    if (current == null) return EmptyLibrary(store: store, openBook: openBook);
    final pal = store.pal;
    // Books already started, apart from the one in hand.
    final previous = [
      for (final b in store.books)
        if (b != current && b.progress > 0) b,
    ];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: pal.overPaper,
      child: ColoredBox(
        color: pal.paper,
        child: DefaultTextStyle(
          style: txt(16, color: pal.ink),
          child: SafeArea(
            bottom: false,
            child: ListView(
              // Keeps the scroll position while another tab is on screen.
              key: const PageStorageKey('home'),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Row(
                    children: [
                      Expanded(child: Text('Bhashya', style: txt(32, weight: 800))),
                      Btn.icon(
                        Ph.user,
                        label: 'Profile',
                        color: pal.soft,
                        fg: pal.ink,
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(builder: (_) => ProfileScreen(store: store)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 40),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      Text('Hello User', style: txt(40, weight: 800, height: 1.05, spacing: -.8)),
                      Text('Pick up where you left off?', style: txt(18)),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _resume(context, current),
                if (previous.isNotEmpty) ...[
                  const SizedBox(height: 28),
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Row(
                      children: [
                        Expanded(child: Text('Previous reads', style: txt(20, weight: 800))),
                        Btn.pill('See all', color: Colors.transparent, fg: pal.ink, onTap: onLibrary),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 184,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      clipBehavior: Clip.none,
                      itemCount: previous.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, i) => SizedBox(
                        width: 132,
                        child: BookCover(
                          book: previous[i],
                          percentOnly: true,
                          color: coverColor(store, previous[i]),
                          fg: pal.on(coverColor(store, previous[i])),
                          onTap: () => openBook(previous[i]),
                          onLongPress: () => confirmRemove(context, store, previous[i]),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _resume(BuildContext context, Book book) {
    final pal = store.pal;
    final fg = pal.on(pal.hero);
    final accent = pal.c;
    return GestureDetector(
      onLongPress: () => confirmRemove(context, store, book),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        decoration: BoxDecoration(color: pal.hero, borderRadius: BorderRadius.circular(28)),
        child: DefaultTextStyle(
          style: txt(14, color: fg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                book.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: txt(28, weight: 800, height: 1.05, spacing: -.4),
              ),
              const SizedBox(height: 6),
              Text(book.detail),
              const SizedBox(height: 16),
              Row(
                spacing: 16,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: book.progress,
                            minHeight: 8,
                            color: accent,
                            backgroundColor: fg.withValues(alpha: .2),
                            semanticsLabel: 'Reading progress',
                          ),
                        ),
                        Text('${(book.progress * 100).round()}% read'),
                      ],
                    ),
                  ),
                  Btn.icon(
                    Ph.play,
                    label: 'Resume',
                    color: accent,
                    fg: pal.on(accent),
                    size: 64,
                    iconSize: 26,
                    onTap: () => openBook(book),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              DiamondEdge(color: accent),
            ],
          ),
        ),
      ),
    );
  }
}
