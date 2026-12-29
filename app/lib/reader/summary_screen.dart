import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../mascot.dart';
import '../theme.dart';
import '../voice/player.dart';
import '../widgets.dart';

/// What the listener wants once a summary has been heard.
enum After { next, this_ }

/// A chapter's summary, spoken. When it ends it asks before moving on.
class SummaryScreen extends StatefulWidget {
  const SummaryScreen({
    super.key,
    required this.store,
    required this.book,
    required this.title,
    required this.chapter,
    required this.start,
    this.end,
    this.next,
  });
  final AppStore store;
  final Book book;

  /// The chapter being summarised, and where it is in the book.
  final String title;
  final int chapter, start;
  final int? end;

  /// The title of the chapter after it; null after the last one.
  final String? next;

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  Timer? _tick;
  String? _error;
  PlayerState? _now;

  /// Where the knob is while it is being dragged.
  double? _drag;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _tick?.cancel();
    Player.stop().ignore();
    super.dispose();
  }

  Future<void> _fetch() async {
    try {
      final wav = await widget.store.api!.spokenSummary(
        widget.book.id,
        widget.chapter,
        start: widget.start,
        end: widget.end,
        prefs: widget.store.prefs,
      );
      if (!mounted) return;
      await Player.play(wav);
      // Left while the player was getting ready: nothing else would stop it.
      if (!mounted) return await Player.stop();
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) async {
        final now = await Player.state();
        if (mounted) setState(() => _now = now);
      });
    } on Refused catch (error) {
      // A server from before spoken summaries knows no such address.
      if (mounted) {
        setState(
          () => _error = error.reason == 'Not Found' ? 'The server needs updating first.' : error.reason,
        );
      }
    } on Object {
      if (mounted) setState(() => _error = 'Could not get the summary.');
    }
  }

  static String _clock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final pal = widget.store.pal;
    final now = _now;
    final done = now?.done ?? false;
    const fg = Palette.onA;
    final pose = _error != null
        ? MascotPose.sad
        : now == null
        ? MascotPose.loading
        : done
        ? MascotPose.happy
        : now.playing
        ? MascotPose.speaking
        : MascotPose.idle;

    return ReadingClock(
      store: widget.store,
      active: now?.playing ?? false,
      background: true,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: pal.reading,
          body: DefaultTextStyle(
            style: txt(16, color: fg),
            child: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                    child: Row(
                      spacing: 8,
                      children: [
                        Btn.icon(Ph.arrowLeft, label: 'Back', fg: fg, onTap: () => Navigator.pop(context)),
                        Expanded(
                          child: Text(
                            widget.book.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: txt(16, weight: 800),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Fill(
                      main: MainAxisAlignment.center,
                      cross: CrossAxisAlignment.center,
                      spacing: 16,
                      children: [
                        Mascot(widget.store, pose, width: 200),
                        Text(
                          _error ??
                              (now == null
                                  ? 'Making your summary'
                                  : done
                                  ? 'That was the summary'
                                  : 'The AI’s summary of'),
                          textAlign: TextAlign.center,
                          style: txt(now == null || done || _error != null ? 22 : 16, weight: 700),
                        ),
                        Text(
                          widget.title,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: txt(26, weight: 800, height: 1.15),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 240),
                      switchInCurve: const Cubic(.23, 1, .32, 1),
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: SlideTransition(
                          position: Tween(begin: const Offset(0, .12), end: Offset.zero).animate(a),
                          child: child,
                        ),
                      ),
                      child: _error != null
                          ? Btn.cta(
                              'Try again',
                              key: const ValueKey('error'),
                              color: fg,
                              fg: pal.on(fg),
                              onTap: () {
                                setState(() => _error = null);
                                _fetch();
                              },
                            )
                          : done
                          ? _ask(context, pal)
                          : now == null
                          ? const SizedBox(key: ValueKey('wait'), height: 64)
                          : _controls(pal, now),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _controls(Palette pal, PlayerState now) {
    const fg = Palette.onA;
    final length = now.length.inMilliseconds.toDouble().clamp(1, double.infinity).toDouble();
    final at = (_drag ?? now.at.inMilliseconds.toDouble()).clamp(0, length).toDouble();
    return Column(
      key: const ValueKey('controls'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Slider(
          value: at,
          max: length,
          activeColor: fg,
          inactiveColor: fg.withValues(alpha: .25),
          semanticFormatterCallback: (v) => _clock(Duration(milliseconds: v.round())),
          onChanged: (v) => setState(() => _drag = v),
          onChangeEnd: (v) async {
            await Player.seek(Duration(milliseconds: v.round()));
            if (mounted) setState(() => _drag = null);
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_clock(Duration(milliseconds: at.round())), style: txt(12, weight: 600)),
              Text(_clock(now.length), style: txt(12, weight: 600)),
            ],
          ),
        ),
        Btn.icon(
          now.playing ? Ph.pause : Ph.play,
          label: now.playing ? 'Pause' : 'Play',
          color: fg,
          fg: pal.on(fg),
          size: 72,
          iconSize: 32,
          onTap: now.playing ? Player.pause : Player.resume,
        ),
      ],
    );
  }

  /// Nothing moves on until one of these is tapped.
  Widget _ask(BuildContext context, Palette pal) {
    const fg = Palette.onA;
    final next = widget.next;
    return Column(
      key: const ValueKey('ask'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (next != null) ...[
          Text(
            'Move on to “$next”?',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: txt(18, weight: 700),
          ),
          Btn.cta(
            'Yes, next chapter',
            icon: Ph.play,
            color: fg,
            fg: pal.on(fg),
            onTap: () => Navigator.pop(context, After.next),
          ),
        ],
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Btn.pill(
              'Read this chapter',
              color: fg.withValues(alpha: .18),
              fg: fg,
              onTap: () => Navigator.pop(context, After.this_),
            ),
            Btn.pill(
              'Hear it again',
              color: fg.withValues(alpha: .18),
              fg: fg,
              onTap: () async {
                await Player.seek(Duration.zero);
                await Player.resume();
              },
            ),
          ],
        ),
      ],
    );
  }
}
