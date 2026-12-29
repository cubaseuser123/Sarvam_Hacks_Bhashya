import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../mascot.dart';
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
  if (yes != true) return;
  try {
    if (book.remote) await store.api?.remove(book.id);
    store.removeBook(book);
  } on Object {
    if (context.mounted) say(context, 'Could not remove it from the server');
  }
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
                    book.failed
                        ? 'Failed'
                        : !book.readable
                        ? 'Getting ready…'
                        : book.remote && book.progress == 0
                        ? 'Ready'
                        : '${(book.progress * 100).round()}%${percentOnly ? '' : ' read'}',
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
                Center(child: Mascot(store, MascotPose.reading, width: 200)),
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

/// Grain and knots drawn over timber, with seams between boards on the back panel.
class _Grain extends CustomPainter {
  const _Grain(this.seed, {this.upright = false, this.boards = false});
  final int seed;
  final bool upright, boards;

  static const _darkLine = Color(0x40281204);
  static const _lightLine = Color(0x2EFFDCA8);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    // Drawn along x, and turned a quarter for upright grain.
    if (upright) {
      canvas
        ..translate(size.width, 0)
        ..rotate(math.pi / 2);
    }
    final length = upright ? size.height : size.width;
    final across = upright ? size.width : size.height;
    final random = math.Random(seed);
    final line = Paint()..style = PaintingStyle.stroke;

    for (var y = 1.5; y < across; y += 2.5 + random.nextDouble() * 5) {
      line
        ..strokeWidth = .5 + random.nextDouble() * 1.3
        ..color = random.nextInt(3) == 0 ? _lightLine : _darkLine;
      final path = Path()..moveTo(0, y);
      for (var x = 0.0; x < length;) {
        final step = 36 + random.nextDouble() * 70;
        path.quadraticBezierTo(x + step / 2, y + (random.nextDouble() - .5) * 6, x + step, y);
        x += step;
      }
      canvas.drawPath(path, line);
    }

    line
      ..strokeWidth = 1
      ..color = _darkLine;
    for (var i = 0; i < (length * across / 14000).ceil(); i++) {
      final at = Offset(random.nextDouble() * length, random.nextDouble() * across);
      for (var ring = 3; ring > 0; ring--) {
        canvas.drawOval(Rect.fromCenter(center: at, width: ring * 8, height: ring * 2.6), line);
      }
    }

    if (boards) {
      for (var y = 58.0; y < across - 20; y += 58) {
        canvas.drawLine(Offset(0, y), Offset(length, y), line..strokeWidth = 2);
        canvas.drawLine(
          Offset(0, y + 2),
          Offset(length, y + 2),
          Paint()
            ..color = _lightLine
            ..strokeWidth = 1,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Grain old) => old.seed != seed;
}

/// One level of the bookcase: the books, the two side walls and the plank they stand on.
class _ShelfRow extends StatelessWidget {
  const _ShelfRow({required this.books, required this.columns, required this.level, required this.dim});
  final List<Widget> books;
  final int columns;

  /// Counted from the top. Also varies the grain, so no two levels match.
  final int level;

  /// Shades the timber on a dark page.
  final bool dim;

  Color _tone(Color timber) => dim ? Color.lerp(timber, Colors.black, .3)! : timber;

  static const _wood = Color(0xFFA9713F);
  static const _light = Color(0xFFCB955C);
  static const _shade = Color(0xFF75492A);
  static const _back = Color(0xFF93603A);

  /// A board seen edge on: the shelf under each level, and the rail on top.
  Widget _plank(int seed) => Container(
    height: 14,
    foregroundDecoration: const BoxDecoration(
      // The lit top edge.
      border: Border(top: BorderSide(color: Color(0x40FFE3B8), width: 1.5)),
    ),
    decoration: BoxDecoration(
      borderRadius: const BorderRadius.all(Radius.circular(2)),
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [_tone(_light), _tone(_light), _tone(_shade)],
        stops: const [0, .45, 1],
      ),
    ),
    child: CustomPaint(size: Size.infinite, painter: _Grain(seed)),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (level == 0) _plank(99),
        ColoredBox(
          color: _tone(_wood),
          child: CustomPaint(
            painter: _Grain(level * 3, upright: true),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: DecoratedBox(
                // Darker just under the plank above.
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [_tone(_shade), _tone(_back)],
                    stops: const [0, .3],
                  ),
                ),
                child: CustomPaint(
                  painter: _Grain(level * 3 + 1, upright: true, boards: true),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 18, 10, 0),
                    child: Row(
                      spacing: 10,
                      children: [
                        for (var i = 0; i < columns; i++)
                          Expanded(
                            child: AspectRatio(aspectRatio: .66, child: i < books.length ? books[i] : null),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        _plank(level * 3 + 2),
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
            child: Stack(
              children: [
                CustomScrollView(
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
                                child: Text(
                                  'Library',
                                  style: txt(62, weight: 800, height: .92, spacing: -1.86),
                                ),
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
                          level: level,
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
                    // Room at the end, so the last level can be scrolled clear of the mascot.
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(24, 14, 96, 76),
                      sliver: SliverToBoxAdapter(child: Text('Hold a book to remove it.', style: txt(13))),
                    ),
                  ],
                ),
                Buddy(store),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
