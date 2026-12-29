import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/seed.dart';
import '../icons.dart';
import '../theme.dart';
import '../voice/voice_ring.dart';
import '../widgets.dart';
import 'motion.dart';
import 'reader_controller.dart';
import 'sheets.dart';

/// Where you are in the chapter, then pause, mic and skip.
class Dock extends StatelessWidget {
  const Dock({super.key, required this.c});
  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final pal = c.store.pal;
    final wash = pal.wash;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          _SeekBar(c),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Btn.icon(
                c.playing ? Ph.pause : Ph.play,
                label: c.playing ? 'Pause' : 'Play',
                color: wash,
                size: 56,
                onTap: c.togglePlay,
              ),
              // In a live call speaking is enough to ask, so the mic is only for muting.
              c.live != null
                  ? MicButton(
                      muted: c.muted,
                      color: pal.ink,
                      fg: pal.paper,
                      onTap: () {
                        c.toggleMute();
                        say(context, c.muted ? 'Mic muted' : 'Mic on. Just speak to ask');
                      },
                    )
                  : Btn.icon(
                      Ph.mic,
                      label: 'Speak',
                      color: pal.ink,
                      fg: pal.paper,
                      size: 72,
                      iconSize: 34,
                      onTap: c.listen,
                    ),
              Btn.icon(
                Ph.skip,
                label: 'Skip',
                color: wash,
                size: 56,
                onTap: () {
                  c.skip();
                  say(context, 'Skipped. Logged under Missed');
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The chapter as a bar with a mark where each section starts; drag the knob to move.
/// Above it, the name of where the knob is, and arrows to the chapters either side.
class _SeekBar extends StatefulWidget {
  const _SeekBar(this.c);
  final ReaderController c;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  /// Where the knob is while it is being dragged.
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final last = (c.length - 1).toDouble();
    final color = DefaultTextStyle.of(context).style.color!;
    final marks = c.sections;
    final chapters = c.text?.chapters ?? const <(int, String)>[];
    final at = chapters.indexWhere((e) => e.$1 == c.text?.index);
    final many = chapters.length > 1 && at >= 0;
    final shown = (_drag ?? c.position.toDouble()).round();
    final here = marks.where((m) => m.$1 <= shown).lastOrNull;
    final name = here?.$2 ?? c.text?.title ?? '';
    // A long chapter moves the knob less than a pixel a sentence, so the count is spelled out.
    final start = here?.$1 ?? 0;
    final end = marks.where((m) => m.$1 > shown).firstOrNull?.$1 ?? c.length;
    final count = marks.isEmpty
        ? 'Sentence ${shown + 1} of ${c.length}'
        : '${shown - start + 1} of ${end - start} in this section · '
              '${(shown + 1) * 100 ~/ c.length}% of chapter';

    Widget arrow(IconData icon, String label, int to) {
      final there = to >= 0 && to < chapters.length;
      return Opacity(
        opacity: there ? 1 : .3,
        child: Btn.icon(
          icon,
          label: label,
          size: 36,
          iconSize: 18,
          onTap: there ? () => c.openChapter(chapters[to].$1) : null,
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (many || marks.isNotEmpty)
          Row(
            children: [
              if (many) arrow(Ph.caretLeft, 'Previous chapter', at - 1),
              Expanded(
                child: Text(
                  many ? '${at + 1}/${chapters.length} · $name' : name,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: txt(13, weight: 700),
                ),
              ),
              if (many) arrow(Ph.caretRight, 'Next chapter', at + 1),
            ],
          ),
        if (last >= 1)
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
              trackShape: _Marked([for (final (i, _) in marks) i / last]),
            ),
            child: Slider(
              value: (_drag ?? c.position.toDouble()).clamp(0, last),
              max: last,
              activeColor: color,
              inactiveColor: color.withValues(alpha: .25),
              semanticFormatterCallback: (v) => 'Sentence ${v.round() + 1} of ${c.length}',
              onChanged: (v) => setState(() => _drag = v),
              onChangeEnd: (v) {
                setState(() => _drag = null);
                // Let go close to a section's start and it goes there; only long chapters need it.
                var to = v.round();
                for (final (i, _) in marks) {
                  if ((i - to).abs() <= c.length ~/ 50) to = i;
                }
                c.seek(to);
              },
            ),
          ),
        if (c.text != null && last >= 1) Text(count, style: txt(12, weight: 600)),
      ],
    );
  }
}

/// The slider's track with a tick at each of [at], given as fractions of its length.
class _Marked extends RoundedRectSliderTrackShape {
  const _Marked(this.at);
  final List<double> at;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final tick = Paint()
      ..color = sliderTheme.activeTrackColor!
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (final part in at) {
      final x = track.left + track.width * part;
      context.canvas.drawLine(Offset(x, track.center.dy - 7), Offset(x, track.center.dy + 7), tick);
    }
  }
}

/// Sound bars plus whatever follows them, wrapping on narrow screens.
Widget _speaking(ReaderController c, Color color, List<Widget> after) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 24),
  child: ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Eq(color: color, playing: c.playing),
          ...after,
        ],
      ),
    ),
  ),
);

class ReadView extends StatelessWidget {
  const ReadView({super.key, required this.c});
  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final words = c.sentence.split(' ');
    // At least 3:1 against each background.
    const unread = .55;
    // Smaller type when the phone is short for its text size.
    final short = MediaQuery.sizeOf(context).height / MediaQuery.textScalerOf(context).scale(1) < 620;
    return Column(
      children: [
        Expanded(
          child: Fill(
            main: MainAxisAlignment.center,
            spacing: 24,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(c.previous, style: txt(20, color: Palette.onA.withValues(alpha: .8))),
                  // The server's books carry no citation marks yet.
                  if (c.live == null)
                    Btn(
                      color: const Color(0x33FFFFFF),
                      radius: 14,
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      onTap: () => showCitation(context, c),
                      child: Text('[12]', style: txt(14), semanticsLabel: 'Citation 12'),
                    ),
                ],
              ),
              // Keeps the sentence on screen on small phones and with large text.
              _KeepInView(
                key: ValueKey(c.book.cursor),
                child: Text.rich(
                  TextSpan(
                    children: [
                      for (final (i, word) in words.indexed)
                        TextSpan(
                          text: '$word ',
                          style: TextStyle(
                            color: Palette.onA.withValues(alpha: i < c.wordsSpoken ? 1 : unread),
                          ),
                        ),
                    ],
                  ),
                  style: txt(short ? 30 : 38, weight: 600, height: 1.14, spacing: -.76),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            spacing: 10,
            children: [
              Eq(color: Palette.onA, playing: c.playing),
              Expanded(
                child: Text(
                  c.asking
                      ? 'The AI asked you something. Answer aloud, or say “skip”'
                      : 'The author, word for word',
                  style: txt(15, weight: 700, height: 1.2),
                ),
              ),
              if (c.live == null) Btn.pill('Figure next', onTap: c.openFigure),
            ],
          ),
        ),
        Dock(c: c),
      ],
    );
  }
}

/// Scrolls [child] into view when it first appears.
class _KeepInView extends StatefulWidget {
  const _KeepInView({super.key, required this.child});
  final Widget child;

  @override
  State<_KeepInView> createState() => _KeepInViewState();
}

class _KeepInViewState extends State<_KeepInView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Says these are not the author's words; a red tag where the screens share one navy.
class _AiLabel extends StatelessWidget {
  const _AiLabel(this.pal);
  final Palette pal;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      'The AI is talking, not the author',
      style: txt(16, weight: 700, color: pal.dark ? pal.on(pal.e) : null),
    );
    if (!pal.dark) return text;
    return DecoratedBox(
      decoration: BoxDecoration(color: pal.e, borderRadius: BorderRadius.circular(20)),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: text),
    );
  }
}

/// The four pipeline stages. The chosen one is filled and steps out to the right.
class _Steps extends StatelessWidget {
  const _Steps({required this.ink, required this.paper, required this.on, this.onTap});
  final Color ink, paper;
  final int on;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        for (final (i, name) in pipeline.indexed)
          AnimatedPadding(
            duration: const Duration(milliseconds: 400),
            curve: Curves.easeOutBack,
            padding: EdgeInsets.only(left: i == on ? 28 : 0),
            child: Semantics(
              selected: i == on,
              child: Btn(
                onTap: onTap == null ? null : () => onTap!(i),
                width: 250,
                height: 58,
                radius: 18,
                align: Alignment.centerLeft,
                color: i == on ? ink : null,
                fg: i == on ? paper : ink,
                side: BorderSide(color: ink, width: 3),
                child: Text(name, style: txt(24, weight: 800)),
              ),
            ),
          ),
      ],
    );
  }
}

class FigureView extends StatelessWidget {
  const FigureView({super.key, required this.c});
  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final ink = c.store.pal.ink;
    return Column(
      children: [
        Expanded(
          child: Fill(
            children: [
              _AiLabel(c.store.pal),
              Text(
                'Picture a four-stage assembly line. Only the third stage may reword the author.',
                style: txt(27, weight: 800, height: 1.15),
              ),
              _Steps(ink: ink, paper: c.store.pal.paper, on: 1),
            ],
          ),
        ),
        _speaking(c, ink, [
          if (c.busy)
            Text('Busy: back to the book shortly', style: txt(15, weight: 700))
          else ...[
            Btn.pill('Walk me through', onTap: () => c.show(ReaderView.walk)),
            Btn.pill('Keep reading', onTap: () => c.show(ReaderView.code)),
          ],
        ]),
        Dock(c: c),
      ],
    );
  }
}

class WalkView extends StatelessWidget {
  const WalkView({super.key, required this.c});
  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final ink = c.store.pal.ink;
    return Column(
      children: [
        Expanded(
          child: Fill(
            children: [
              Text('Step ${c.step + 1} of 4', style: txt(16, weight: 700)),
              _Steps(ink: ink, paper: c.store.pal.paper, on: c.step, onTap: c.setStep),
              Text(pipelineSteps[c.step], style: txt(26, weight: 600, height: 1.2)),
            ],
          ),
        ),
        _speaking(c, ink, [
          Btn.pill('Next step', onTap: () => c.setStep(c.step + 1)),
          Btn.pill('Keep reading', onTap: () => c.show(ReaderView.code)),
        ]),
        Dock(c: c),
      ],
    );
  }
}

class CodeView extends StatelessWidget {
  const CodeView({super.key, required this.c});
  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final ink = c.store.pal.ink;
    return Column(
      children: [
        Expanded(
          child: Fill(
            children: [
              _AiLabel(c.store.pal),
              Text(
                c.literal
                    ? 'Reading the code as written.'
                    : 'This loop reads normal text straight out, and pauses to explain everything else.',
                style: txt(26, weight: 800, height: 1.15),
              ),
              _CodeBox(c.store.pal, code),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  Btn.pill(c.literal ? 'Explain it' : 'Read the code', onTap: c.toggleLiteral),
                  Btn.pill('Back to the book', onTap: () => c.show(ReaderView.read)),
                ],
              ),
            ],
          ),
        ),
        _speaking(c, ink, [Text('Explaining code', style: txt(15, weight: 700))]),
        Dock(c: c),
      ],
    );
  }
}

/// A figure or code sample from the server, in the AI's words.
class ExplainView extends StatelessWidget {
  const ExplainView({super.key, required this.c});
  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final ink = c.store.pal.ink;
    final part = c.highlight;
    // A walkthrough asked for aloud can start from a sentence beside the figure.
    final block = c.block?.type == 'code' && part == null ? c.block : c.figure ?? c.block;
    final figure = block?.type == 'diagram';
    final words = part == null
        ? block?.explanation ?? block?.text ?? ''
        : block?.steps[part.regionId] ?? part.label;
    final code = block?.code;
    return Column(
      children: [
        Expanded(
          child: Fill(
            children: [
              _AiLabel(c.store.pal),
              if (block?.image != null)
                _Picture(c, block!)
              else if (figure)
                Text('This book has no picture for this figure.', style: txt(15, weight: 700)),
              if (part != null) Text(part.label, style: txt(16, weight: 700)),
              Text(words, style: txt(26, weight: 800, height: 1.15)),
              if (code != null) _CodeBox(c.store.pal, code),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (figure && part == null && !c.busy)
                    Btn.pill('Walk me through', onTap: () => c.live?.walkThrough()),
                  Btn.pill('Keep reading', onTap: c.keepReading),
                ],
              ),
            ],
          ),
        ),
        _speaking(c, ink, [
          Text(figure ? 'Explaining a figure' : 'Explaining code', style: txt(15, weight: 700)),
        ]),
        Dock(c: c),
      ],
    );
  }
}

/// A figure's picture on a white card, as book diagrams are often dark lines on nothing.
class _Picture extends StatelessWidget {
  const _Picture(this.c, this.block);
  final ReaderController c;
  final Block block;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(20),
    child: ColoredBox(
      color: Colors.white,
      child: ConstrainedBox(
        // Leaves room for the words about it.
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .38),
        child: Image.network(
          '${c.store.prefs.server}${block.image}',
          width: double.infinity,
          fit: BoxFit.contain,
          semanticLabel: 'Figure from the book',
          errorBuilder: (context, error, stack) => Padding(
            padding: const EdgeInsets.all(16),
            child: Text('Could not load the picture', style: txt(15, color: Colors.black)),
          ),
        ),
      ),
    ),
  );
}

/// Code as written, scrolling sideways when it is wide.
class _CodeBox extends StatelessWidget {
  const _CodeBox(this.pal, this.text);
  final Palette pal;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: pal.deep,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: pal.edge),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Text(
        text,
        style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 13, height: 1.7, color: Colors.white),
      ),
    ),
  );
}

class ListenView extends StatelessWidget {
  const ListenView({super.key, required this.c});
  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final ink = c.store.pal.ink;
    final live = c.live != null;
    final paper = c.store.pal.paper;
    final mic = live
        ? MicButton(muted: c.muted, color: ink, fg: paper, onTap: c.toggleMute)
        : Btn.icon(
            Ph.mic,
            label: 'Finish speaking',
            color: ink,
            fg: paper,
            size: 150,
            iconSize: 70,
            onTap: c.finishListening,
          );
    return Column(
      children: [
        Expanded(
          child: Fill(
            main: MainAxisAlignment.center,
            cross: CrossAxisAlignment.center,
            spacing: live ? 32 : 56,
            children: [
              Text(
                c.muted ? 'Mic is off' : "I'm listening",
                textAlign: TextAlign.center,
                style: txt(54, weight: 800, height: .95),
              ),
              if (c.figure case final figure? when figure.image != null) _Picture(c, figure),
              live
                  ? VoiceRing(levels: c.levels, size: 72, you: ink, model: ink, child: mic)
                  : Pulse(color: ink, child: mic),
              Text(
                c.live == null
                    ? 'Ask your question.\nThe book is paused on your sentence.'
                    : 'Ask your question.\nThe answer is spoken back to you.',
                textAlign: TextAlign.center,
                style: txt(20),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Btn.cta(
            'Never mind',
            color: ink,
            fg: c.store.pal.paper,
            onTap: () => c.show(ReaderView.read),
          ),
        ),
      ],
    );
  }
}

class AnswerView extends StatelessWidget {
  const AnswerView({super.key, required this.c});
  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final answer = c.answer!;
    final ink = c.store.pal.ink;
    return Column(
      children: [
        Expanded(
          child: Fill(
            spacing: 16,
            children: [
              Text('“${answer.question}”', style: txt(32, weight: 800, height: 1.1)),
              if (c.figure case final figure? when figure.image != null) _Picture(c, figure),
              Text(answer.answer, style: txt(22)),
              Row(
                spacing: 10,
                children: [
                  Expanded(child: Text(answer.source, style: txt(15, weight: 700))),
                  Btn.pill(
                    'Save',
                    icon: Ph.bookmark,
                    onTap: () {
                      c.save();
                      say(context, 'Saved to Memory');
                    },
                  ),
                ],
              ),
              // Shows the time left; the controller's timer does the resuming.
              TweenAnimationBuilder<double>(
                key: ValueKey((answer, c.playing)),
                tween: Tween(begin: 1, end: c.playing ? 0 : 1),
                duration: ReaderController.answerWait,
                builder: (context, value, _) => FractionallySizedBox(
                  widthFactor: value,
                  child: Container(
                    height: 12,
                    decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(6)),
                  ),
                ),
              ),
              Text('Say more, or stay quiet and the book continues.', style: txt(16)),
              // With the server, a web check is asked for aloud.
              if (!answer.fromWeb && c.live == null)
                Btn.pill("“What's the latest figure?”", onTap: c.searchWeb),
            ],
          ),
        ),
        Dock(c: c),
      ],
    );
  }
}

class WebView extends StatelessWidget {
  const WebView({super.key, required this.c});
  final ReaderController c;

  @override
  Widget build(BuildContext context) {
    final ink = c.store.pal.ink;
    return Column(
      children: [
        Expanded(
          child: Fill(
            main: MainAxisAlignment.center,
            cross: CrossAxisAlignment.center,
            spacing: 28,
            children: [
              SizedBox.square(
                dimension: 120,
                child: CircularProgressIndicator(
                  strokeWidth: 12,
                  color: ink,
                  backgroundColor: ink.withValues(alpha: .18),
                  semanticsLabel: 'Searching the web',
                ),
              ),
              Text(
                'Checking outside the book',
                textAlign: TextAlign.center,
                style: txt(30, weight: 800, height: 1.1),
              ),
              Text('This answer will not come from the author.', textAlign: TextAlign.center, style: txt(18)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Btn.cta('Cancel', color: ink, fg: c.store.pal.paper, onTap: () => c.show(ReaderView.answer)),
        ),
      ],
    );
  }
}
