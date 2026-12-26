import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../library/library_screen.dart';
import '../profile/profile_screen.dart';
import '../theme.dart';
import '../widgets.dart';

/// Where the opening animation is: sliding the play button, loading the shelf below, or done.
enum _LoadPhase { card, skeleton, ready }

/// The front screen: a greeting, the book in hand, and what was read before it.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.store,
    required this.openBook,
    required this.onLibrary,
    this.intro = false,
    this.onIntroDone,
  });
  final AppStore store;
  final ValueChanged<Book> openBook;
  final VoidCallback onLibrary;

  /// Plays the opening animation once, when the app is launched.
  final bool intro;
  final VoidCallback? onIntroDone;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  /// 0 = play button on the left, progress hidden; 1 = play button on the right, progress shown.
  late final _slide = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  Timer? _loading;
  var _phase = _LoadPhase.ready;
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final run = widget.intro && widget.store.current != null && !MediaQuery.disableAnimationsOf(context);
    // Marked straight away, so leaving and returning to Home does not replay the intro.
    widget.onIntroDone?.call();
    if (!run) {
      _slide.value = 1;
      return;
    }
    _phase = _LoadPhase.card;
    // ponytail: a fixed wait, because the phone's app-opening transition hides the first few hundred
    // milliseconds. Raise it if the start of the slide is still missed on a slower phone.
    _loading = Timer(const Duration(milliseconds: 500), _slideIn);
  }

  void _slideIn() {
    _slide.forward().whenComplete(() {
      if (!mounted) return;
      setState(() => _phase = _LoadPhase.skeleton);
      _loading = Timer(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _phase = _LoadPhase.ready);
      });
    });
  }

  @override
  void dispose() {
    _loading?.cancel();
    _slide.dispose();
    super.dispose();
  }

  void _openProfile() {
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ProfileScreen(store: widget.store)));
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final current = store.current;
    if (current == null) return EmptyLibrary(store: store, openBook: widget.openBook);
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
                      Btn.icon(Ph.user, label: 'Profile', color: pal.soft, fg: pal.ink, onTap: _openProfile),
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
                      Semantics(
                        button: true,
                        label: 'Hello ${store.prefs.name}, open profile',
                        // Otherwise the text is read out a second time.
                        excludeSemantics: true,
                        onTap: _openProfile,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _openProfile,
                          child: Text.rich(
                            TextSpan(
                              children: [
                                const TextSpan(text: 'Hello '),
                                TextSpan(
                                  text: store.prefs.name,
                                  style: TextStyle(color: pal.a),
                                ),
                              ],
                            ),
                            style: txt(40, weight: 800, height: 1.05, spacing: -.8),
                          ),
                        ),
                      ),
                      Text('Pick up where you left off?', style: txt(18)),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _resume(context, current),
                if (previous.isNotEmpty && _phase != _LoadPhase.card) ...[
                  const SizedBox(height: 28),
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Row(
                      children: [
                        Expanded(child: Text('Previous reads', style: txt(20, weight: 800))),
                        Btn.pill('See all', color: Colors.transparent, fg: pal.ink, onTap: widget.onLibrary),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 184,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: _phase == _LoadPhase.skeleton
                          ? _SkeletonShelf(key: const ValueKey('skeleton-shelf'), pal: pal)
                          : _shelf(previous, pal),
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

  Widget _shelf(List<Book> previous, Palette pal) {
    return ListView.separated(
      // Its own storage key, or it shares (and overwrites) the page's saved scroll position.
      key: const PageStorageKey('previous-shelf'),
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      itemCount: previous.length,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (context, i) => SizedBox(
        width: 132,
        child: BookCover(
          book: previous[i],
          percentOnly: true,
          color: coverColor(widget.store, previous[i]),
          fg: pal.on(coverColor(widget.store, previous[i])),
          onTap: () => widget.openBook(previous[i]),
          onLongPress: () => confirmRemove(context, widget.store, previous[i]),
        ),
      ),
    );
  }

  Widget _resume(BuildContext context, Book book) {
    final pal = widget.store.pal;
    final fg = pal.on(pal.hero);
    final accent = pal.c;
    const playSize = 48.0;
    const gap = 12.0;
    return GestureDetector(
      onLongPress: () => confirmRemove(context, widget.store, book),
      child: Container(
        padding: const EdgeInsets.all(20),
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
              // The play button slides from the left to its place on the right while the
              // progress bar is uncovered behind it.
              AnimatedBuilder(
                animation: _slide,
                builder: (context, _) {
                  final t = Curves.easeInOutCubic.transform(_slide.value);
                  final percent = (book.progress * t * 100).round();
                  return LayoutBuilder(
                    builder: (context, box) {
                      final barWidth = (box.maxWidth - playSize - gap).clamp(0.0, double.infinity);
                      return SizedBox(
                        height: playSize,
                        child: Stack(
                          children: [
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: barWidth,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: 6,
                                children: [
                                  // Fades in as the button clears it, so no clipped "d" peeks out at the start.
                                  Opacity(opacity: (t * 4).clamp(0.0, 1.0), child: Text('$percent% read')),
                                  ClipRRect(
                                    clipper: _Reveal(t),
                                    child: LinearProgressIndicator(
                                      value: book.progress,
                                      minHeight: 8,
                                      borderRadius: BorderRadius.circular(4),
                                      color: accent,
                                      backgroundColor: fg.withValues(alpha: .2),
                                      semanticsLabel: 'Reading progress',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Positioned(
                              left: (box.maxWidth - playSize) * t,
                              top: 0,
                              width: playSize,
                              height: playSize,
                              child: Btn.icon(
                                Ph.play,
                                label: 'Resume',
                                color: accent,
                                fg: pal.on(accent),
                                size: playSize,
                                iconSize: 21,
                                onTap: () => widget.openBook(book),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Clips the progress bar to the first [t] of its width, keeping that end rounded.
class _Reveal extends CustomClipper<RRect> {
  const _Reveal(this.t);
  final double t;

  @override
  RRect getClip(Size size) =>
      RRect.fromLTRBR(0, 0, size.width * t.clamp(0, 1), size.height, Radius.circular(size.height / 2));

  @override
  bool shouldReclip(_Reveal old) => old.t != t;
}

/// Three cover-shaped placeholders with a moving shine, shown while the shelf loads.
class _SkeletonShelf extends StatefulWidget {
  const _SkeletonShelf({super.key, required this.pal});
  final Palette pal;

  @override
  State<_SkeletonShelf> createState() => _SkeletonShelfState();
}

class _SkeletonShelfState extends State<_SkeletonShelf> with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))
    ..repeat();

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    final shine = pal.dark ? pal.ink.withValues(alpha: .2) : Colors.white.withValues(alpha: .6);
    final line = pal.ink.withValues(alpha: pal.dark ? .14 : .1);
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _sweep,
        builder: (context, child) {
          final x = -1.6 + 3.2 * _sweep.value;
          return ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (bounds) => LinearGradient(
              colors: [shine.withValues(alpha: 0), shine, shine.withValues(alpha: 0)],
              begin: Alignment(x - .7, 0),
              end: Alignment(x + .7, 0),
            ).createShader(bounds),
            child: child,
          );
        },
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 3,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, i) => Container(
            width: 132,
            decoration: BoxDecoration(color: pal.soft, borderRadius: BorderRadius.circular(BookCover.radius)),
            child: Stack(
              children: [
                Positioned(left: 10, top: 0, bottom: 0, width: 2, child: ColoredBox(color: line)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      FractionallySizedBox(widthFactor: .85, child: _SkeletonBar(color: line)),
                      FractionallySizedBox(widthFactor: .55, child: _SkeletonBar(color: line)),
                      FractionallySizedBox(widthFactor: .34, child: _SkeletonBar(color: line)),
                    ],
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

class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    height: 12,
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
  );
}
