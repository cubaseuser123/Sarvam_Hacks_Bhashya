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
              if (c.live != null)
                Btn.icon(
                  Ph.micOff,
                  label: c.muted ? 'Unmute' : 'Mute',
                  color: c.muted ? pal.ink : wash,
                  fg: c.muted ? pal.paper : null,
                  onTap: () {
                    c.toggleMute();
                    say(context, c.muted ? 'Mic muted. Tap the mic to talk' : 'Mic on');
                  },
                ),
              Btn.icon(
                c.playing ? Ph.pause : Ph.play,
                label: c.playing ? 'Pause' : 'Play',
                color: wash,
                size: 56,
                onTap: c.togglePlay,
              ),
              Btn.icon(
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
              // Balances the mute button, so the mic stays in the middle.
              if (c.live != null) const SizedBox(width: 48),
            ],
          ),
        ],
      ),
    );
  }
}

/// The chapter as a bar; drag the knob to go back or forward.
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
    if (last < 1) return const SizedBox.shrink();
    final color = DefaultTextStyle.of(context).style.color!;
    return SliderTheme(
      data: SliderTheme.of(context)
          .copyWith(trackHeight: 5, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9)),
      child: Slider(
        value: (_drag ?? c.position.toDouble()).clamp(0, last),
        max: last,
        activeColor: color,
        inactiveColor: color.withValues(alpha: .25),
        semanticFormatterCallback: (v) => 'Sentence ${v.round() + 1} of ${c.length}',
        onChanged: (v) => setState(() => _drag = v),
        onChangeEnd: (v) {
          setState(() => _drag = null);
          c.seek(v.round());
        },
      ),
    );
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
    final unread = c.store.prefs.colours == Colours.saffron ? .68 : .55;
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
    final block = c.block;
    final figure = block?.type == 'diagram';
    final part = c.highlight;
    final words = part == null
        ? block?.explanation ?? block?.text ?? ''
        : block?.steps[part.regionId] ?? part.label;
    final code = block?.code;
    final picture = block?.image;
    return Column(
      children: [
        Expanded(
          child: Fill(
            children: [
              _AiLabel(c.store.pal),
              if (picture != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.network(
                    '${c.store.prefs.server}$picture',
                    semanticLabel: 'Figure from the book',
                    errorBuilder: (context, error, stack) =>
                        Text('Could not load the picture', style: txt(15)),
                  ),
                ),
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
    final mic = Btn.icon(
      Ph.mic,
      label: 'Finish speaking',
      color: ink,
      fg: c.store.pal.paper,
      size: live ? 72 : 150,
      iconSize: live ? 34 : 70,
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
              Text("I'm listening", textAlign: TextAlign.center, style: txt(54, weight: 800, height: .95)),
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
