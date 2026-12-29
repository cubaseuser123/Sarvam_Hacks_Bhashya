import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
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
            canPop: c.view == ReaderView.read,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) c.show(ReaderView.read);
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
                          child: SafeArea(
                            child: Column(
                              children: [
                                _bar(context, foreground),
                                Expanded(
                                  child: switch (c.view) {
                                    ReaderView.read => ReadView(c: c),
                                    ReaderView.figure => FigureView(c: c),
                                    ReaderView.walk => WalkView(c: c),
                                    ReaderView.code => CodeView(c: c),
                                    ReaderView.listen => ListenView(c: c),
                                    ReaderView.answer => AnswerView(c: c),
                                    ReaderView.web => WebView(c: c),
                                    ReaderView.explain => ExplainView(c: c),
                                  },
                                ),
                              ],
                            ),
                          ),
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

  Widget _bar(BuildContext context, Color fg) {
    c.screenReader = MediaQuery.accessibleNavigationOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Row(
        spacing: 8,
        children: [
          Btn.icon(Ph.arrowLeft, label: 'Back', fg: fg, onTap: () => Navigator.pop(context)),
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
                    maxLines: 2,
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
