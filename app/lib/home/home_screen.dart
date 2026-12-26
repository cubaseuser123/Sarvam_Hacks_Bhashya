import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../library/library_screen.dart';
import '../memory/recall_screen.dart';
import '../profile/profile_screen.dart';
import '../theme.dart';
import '../widgets.dart';

/// The front screen: the book in hand, the rest of the shelf, and what there is to quiz.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.store,
    required this.openBook,
    required this.onLibrary,
    required this.onMemory,
  });
  final AppStore store;
  final ValueChanged<Book> openBook;
  final VoidCallback onLibrary, onMemory;

  @override
  Widget build(BuildContext context) {
    final current = store.current;
    if (current == null) return EmptyLibrary(store: store, openBook: openBook);
    final pal = store.pal;
    final others = [
      for (final b in store.books)
        if (b != current) b,
    ];
    final saved = store.itemsOf(MemoryKind.saved).length;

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
                const SizedBox(height: 16),
                _resume(context, current),
                if (others.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Row(
                      children: [
                        Expanded(child: Text('Your books', style: txt(20, weight: 800))),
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
                      itemCount: others.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, i) => SizedBox(
                        width: 132,
                        child: BookCover(
                          book: others[i],
                          color: coverColor(store, others[i]),
                          fg: pal.on(coverColor(store, others[i])),
                          onTap: () => openBook(others[i]),
                          onLongPress: () => confirmRemove(context, store, others[i]),
                        ),
                      ),
                    ),
                  ),
                ],
                if (saved > 0) ...[const SizedBox(height: 20), _quiz(context, saved)],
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
    final accent = pal.dark ? pal.e : pal.c;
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
                  Btn(
                    color: accent,
                    fg: pal.on(accent),
                    height: 52,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    onTap: () => openBook(book),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        if (book.sample) const Icon(Ph.play, size: 18),
                        Text(book.sample ? 'Resume' : 'Not ready yet', style: txt(18, weight: 800)),
                      ],
                    ),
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

  Widget _quiz(BuildContext context, int saved) {
    final pal = store.pal;
    return Btn(
      radius: 24,
      color: pal.dark ? pal.panel : pal.soft,
      fg: pal.ink,
      padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
      onTap: onMemory,
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(saved == 1 ? '1 line saved' : '$saved lines saved', style: txt(18, weight: 800)),
                Text('Quiz yourself on them', style: txt(14)),
              ],
            ),
          ),
          Btn.icon(
            Ph.mic,
            label: 'Quiz me',
            color: pal.a,
            fg: pal.on(pal.a),
            size: 56,
            onTap: () =>
                Navigator.push(context, MaterialPageRoute<void>(builder: (_) => RecallScreen(store: store))),
          ),
        ],
      ),
    );
  }
}
