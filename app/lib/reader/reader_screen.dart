import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../mascot.dart';
import '../theme.dart';
import '../voice/voice.dart';
import '../widgets.dart';
import 'motion.dart';
import 'reader_controller.dart';
import 'sheets.dart';
import 'views.dart';

/// Views that flood in from the mic; the rest fade.
const _flooded = {ReaderView.figure, ReaderView.listen, ReaderView.web, ReaderView.explain};

/// One screen; reading, explaining and asking are states of it, not routes.
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.store,
    required this.book,
    required this.voice,
    required this.openMissed,
    this.text,
  });
  final AppStore store;
  final Book book;

  /// The screen owns the session and disposes it.
  final VoiceSession voice;
  final VoidCallback openMissed;

  /// The server chapter to read; null for a sample book.
  final ChapterText? text;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late final c = ReaderController(widget.store, widget.book, widget.voice, text: widget.text);

  /// Whether the top bar and the player are out; a tap on the page puts them away.
  var _bars = true;
  var _leaving = false;

  /// Asks before the book is closed, holding it meanwhile.
  Future<void> _leave() async {
    if (_leaving) return;
    if (c.starting) return Navigator.pop(context);
    _leaving = true;
    final wasPlaying = c.playing;
    if (wasPlaying) c.togglePlay();
    final pal = widget.store.pal;
    final leave = await showDialog<bool>(
      context: context,
      barrierColor: pal.deep.withValues(alpha: .7),
      builder: (context) => AppDialog(
        pal: pal,
        title: 'Leaving so soon?',
        body: Column(
          spacing: 12,
          children: [
            Mascot(widget.store, MascotPose.sad, width: 150),
            Text('2 more pages?', textAlign: TextAlign.center, style: txt(20, weight: 700)),
          ],
        ),
        actions: [
          Btn.pill('Leave', color: pal.soft, fg: pal.ink, onTap: () => Navigator.pop(context, true)),
          Btn.pill('Keep going', color: pal.a, fg: pal.on(pal.a), onTap: () => Navigator.pop(context, false)),
        ],
      ),
    );
    _leaving = false;
    if (!mounted) return;
    if (leave == true) return Navigator.pop(context);
    if (wasPlaying && !c.playing) c.togglePlay();
  }

  @override
  void initState() {
    super.initState();
    c.onNotice = (message) {
      if (mounted) say(context, message);
    };
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([c, widget.store]),
      builder: (context, _) {
        final pal = widget.store.pal;
        // Light sets flood the screen with a colour per state; dark ones stay dark.
        final (background, foreground) = switch (c.view) {
          ReaderView.read => (pal.reading, Palette.onA),
          ReaderView.figure ||
          ReaderView.walk ||
          ReaderView.code ||
          ReaderView.explain => (pal.dark ? pal.panel : pal.b, pal.ink),
          ReaderView.listen || ReaderView.answer => (pal.dark ? pal.paper : pal.c, pal.ink),
          ReaderView.web => (pal.dark ? pal.panel : pal.d, pal.ink),
        };

        return ReadingClock(
          store: widget.store,
          active: c.playing && c.link == null,
          background: true,
          child: PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              c.view == ReaderView.read ? _leave() : c.show(ReaderView.read);
            },
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: c.view == ReaderView.read ? SystemUiOverlayStyle.light : pal.overPaper,
              child: Scaffold(
                backgroundColor: background,
                body: LinkBanner(
                  state: c.link,
                  onRetry: () => c.live?.retry(),
                  child: AnimatedSwitcher(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 600),
                    switchInCurve: Curves.easeInOutCubic,
                    switchOutCurve: const Threshold(0),
                    layoutBuilder: (current, previous) =>
                        Stack(fit: StackFit.expand, children: [...previous, ?current]),
                    // Every child keeps the same wrapper in and out, so nothing remounts mid-transition.
                    transitionBuilder: (child, animation) {
                      final view = (child.key! as ValueKey<ReaderView>).value;
                      return _flooded.contains(view)
                          ? AnimatedBuilder(
                              animation: animation,
                              child: child,
                              builder: (context, child) =>
                                  ClipPath(clipper: Flood(animation.value), child: child),
                            )
                          : FadeTransition(opacity: animation, child: child);
                    },
                    child: KeyedSubtree(
                      key: ValueKey(c.view),
                      child: ColoredBox(
                        color: background,
                        child: DefaultTextStyle(
                          style: txt(16, color: foreground),
                          child: _page(context, background, foreground),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The top bar, the view, and under it the player, each bar able to slide off its own edge.
  Widget _page(BuildContext context, Color background, Color fg) {
    // Listening and searching have a button of their own where the player would be.
    final player = c.view != ReaderView.listen && c.view != ReaderView.web;
    final out = _bars || !player || c.starting || MediaQuery.accessibleNavigationOf(context);
    final roomy = !out;
    final edge = MediaQuery.paddingOf(context);
    final surface = Color.alphaBlend(fg.withValues(alpha: .08), background);
    const round = Radius.circular(28);
    return Column(
      children: [
        _Slide(
          out: out,
          up: true,
          child: Material(
            color: surface,
            borderRadius: const BorderRadius.vertical(bottom: round),
            child: SafeArea(bottom: false, child: _bar(context, fg)),
          ),
        ),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: player && !c.starting ? () => setState(() => _bars = !_bars) : null,
            // Keeps clear of the status bar and the gesture line once the bars are gone.
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 260),
              curve: const Cubic(.23, 1, .32, 1),
              padding: EdgeInsets.only(top: out ? 0 : edge.top, bottom: out && player ? 0 : edge.bottom),
              child: switch (c.view) {
                ReaderView.read => ReadView(c: c, roomy: roomy),
                ReaderView.figure => FigureView(c: c, roomy: roomy),
                ReaderView.walk => WalkView(c: c, roomy: roomy),
                ReaderView.code => CodeView(c: c, roomy: roomy),
                ReaderView.listen => ListenView(c: c),
                ReaderView.answer => AnswerView(c: c, roomy: roomy),
                ReaderView.web => WebView(c: c),
                ReaderView.explain => ExplainView(c: c, roomy: roomy),
              },
            ),
          ),
        ),
        if (player)
          _Slide(
            out: out,
            up: false,
            child: Material(
              color: surface,
              borderRadius: const BorderRadius.vertical(top: round),
              child: SafeArea(top: false, child: Dock(c: c)),
            ),
          ),
      ],
    );
  }

  Widget _bar(BuildContext context, Color fg) {
    c.screenReader = MediaQuery.accessibleNavigationOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Row(
        spacing: 4,
        children: [
          Btn.icon(Ph.arrowLeft, label: 'Back', fg: fg, onTap: _leave),
          Expanded(
            child: Btn(
              radius: 12,
              padding: EdgeInsets.zero,
              align: Alignment.centerLeft,
              fg: fg,
              onTap: () => showChapters(context, c, () {
                Navigator.pop(context);
                widget.openMissed();
              }),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.book.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: txt(16, weight: 800, height: 1.2),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Flexible(
                        child: Text(
                          c.text?.title ?? 'Chapter 2',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: txt(13),
                        ),
                      ),
                      Icon(Ph.caretDown, size: 13, color: fg),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Btn.pill(
            c.busy ? 'Busy' : 'Normal',
            fg: fg,
            onTap: () {
              widget.store.updatePrefs((p) => p.mode = c.busy ? Mode.normal : Mode.busy);
              c.refresh();
              say(
                context,
                c.busy ? 'Busy: no questions, keeps reading' : 'Normal: asks before walking through figures',
              );
            },
          ),
          Btn.icon(Ph.sliders, label: 'Reading settings', fg: fg, onTap: () => showSettings(context, c)),
        ],
      ),
    );
  }
}

/// A bar that slides off the top or the bottom, giving its room to the page.
class _Slide extends StatelessWidget {
  const _Slide({required this.out, required this.up, required this.child});
  final bool out, up;
  final Widget child;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    excluding: !out,
    child: ClipRect(
      child: AnimatedAlign(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : Duration(milliseconds: out ? 260 : 200),
        curve: const Cubic(.23, 1, .32, 1),
        // Held by its far edge, so it leaves through the near one.
        alignment: up ? Alignment.bottomCenter : Alignment.topCenter,
        heightFactor: out ? 1 : 0,
        child: child,
      ),
    ),
  );
}
