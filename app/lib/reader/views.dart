import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/seed.dart';
import '../icons.dart';
import '../mascot.dart';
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
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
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
                // Nothing is skipped while the call is down, so nothing is said.
                onTap: c.link != null
                    ? null
                    : () {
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
/// At its ends, arrows to the chapters either side.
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

    Widget arrow(IconData icon, String label, int to) {
      final there = to >= 0 && to < chapters.length;
      return Opacity(
        opacity: there ? 1 : .3,
        child: Btn.icon(
          icon,
          label: label,
          size: 40,
          iconSize: 18,
          onTap: there ? () => c.openChapter(chapters[to].$1) : null,
        ),
      );
    }

    return Row(
      children: [
        if (many) arrow(Ph.caretLeft, 'Previous chapter', at - 1),
        Expanded(
          child: last < 1
              ? const SizedBox(height: 40)
              : SliderTheme(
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
        ),
        if (many) arrow(Ph.caretRight, 'Next chapter', at + 1),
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

/// Little height for the text size the phone asks for.
bool _short(BuildContext context) =>
    MediaQuery.sizeOf(context).height / MediaQuery.textScalerOf(context).scale(1) < 620;

/// The foot of the page: the mascot, what she says beside her, and what can be asked under them.
/// She grows when the bars are put away.
class _Stage extends StatelessWidget {
  const _Stage(
    this.c, {
    required this.roomy,
    required this.pose,
    required this.says,
    this.lead,
    this.actions = const [],
    this.ai = false,
    this.back,
  });
  final ReaderController c;
  final bool roomy, ai;
  final MascotPose pose;
  final String says;

  /// Before the words in her bubble.
  final Widget? lead;
  final List<Widget> actions;
  final Color? back;

  @override
  Widget build(BuildContext context) {
    final pal = c.store.pal;
    final fg = DefaultTextStyle.of(context).style.color!;
    // The AI's own words are marked in a colour the book's never have.
    final fill = !ai
        ? fg.withValues(alpha: .14)
        : pal.dark
        ? pal.e
        : pal.paper;
    final still = MediaQuery.disableAnimationsOf(context);
    final short = _short(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 10, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 8,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: _Spawn(
                      step: 0,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: fill,
                          // The square corner is the one that points at her.
                          borderRadius: const BorderRadius.all(Radius.circular(20))
                              .copyWith(bottomRight: const Radius.circular(4)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 8,
                            children: [
                              ?lead,
                              Flexible(
                                child: Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    says,
                                    style: txt(
                                      14,
                                      weight: 700,
                                      height: 1.25,
                                      color: ai ? pal.on(fill) : null,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              TweenAnimationBuilder<double>(
                tween: Tween(
                  end: roomy
                      ? 128
                      : short
                      ? 60
                      : 84,
                ),
                duration: still ? Duration.zero : const Duration(milliseconds: 260),
                curve: const Cubic(.23, 1, .32, 1),
                builder: (context, width, _) => Mascot(c.store, pose, width: width, back: back),
              ),
            ],
          ),
          if (actions.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final (i, action) in actions.indexed) _Spawn(step: i + 1, child: action)],
            ),
        ],
      ),
    );
  }
}

/// Comes out from the mascot's side, each a moment after the one before.
class _Spawn extends StatelessWidget {
  const _Spawn({required this.step, required this.child});
  final int step;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    const each = 50, length = 240;
    final total = length + each * step;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(each * step / total, 1, curve: const Cubic(.23, 1, .32, 1)),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(24 * (1 - t), 0),
          child: Transform.scale(scale: .95 + .05 * t, alignment: Alignment.centerRight, child: child),
        ),
      ),
      child: child,
    );
  }
}

class ReadView extends StatelessWidget {
  const ReadView({super.key, required this.c, required this.roomy});
  final ReaderController c;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final words = c.sentence.split(' ');
    // At least 3:1 against each background.
    const unread = .55;
    // Smaller type when the phone is short for its text size.
    final short = _short(context);
    return Column(
      children: [
        Expanded(
          child: Fill(
            main: MainAxisAlignment.center,
            spacing: 24,
            children: [
              if (c.starting) ...[
                Center(child: Mascot(c.store, MascotPose.loading, width: 190)),
                Center(child: Text('Getting your book ready', style: txt(20, weight: 700))),
              ] else ...[
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(c.previous, style: txt(17, color: Palette.onA.withValues(alpha: .8))),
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
                  key: ValueKey((c.book.cursor, roomy)),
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
                    style: txt(short ? 25 : 30, weight: 600, height: 1.2, spacing: -.5),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!c.starting)
          _Stage(
            c,
            roomy: roomy,
            pose: c.asking
                ? MascotPose.listening
                : c.playing
                ? MascotPose.reading
                : MascotPose.idle,
            lead: Eq(color: Palette.onA, playing: c.playing),
            says: c.asking
                ? 'The AI asked you something. Answer aloud, or say “skip”'
                : 'The author, word for word',
            actions: [if (c.live == null) Btn.pill('Figure next', onTap: c.openFigure)],
          ),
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

const _aiSays = 'The AI is talking, not the author';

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
  const FigureView({super.key, required this.c, required this.roomy});
  final ReaderController c;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final ink = c.store.pal.ink;
    return Column(
      children: [
        Expanded(
          child: Fill(
            children: [
              Text(
                'Picture a four-stage assembly line. Only the third stage may reword the author.',
                style: txt(22, weight: 800, height: 1.2),
              ),
              _Steps(ink: ink, paper: c.store.pal.paper, on: 1),
            ],
          ),
        ),
        _Stage(
          c,
          roomy: roomy,
          ai: true,
          pose: c.playing ? MascotPose.speaking : MascotPose.idle,
          says: c.busy ? 'The AI talking. Back to the book shortly' : _aiSays,
          actions: [
            if (!c.busy) ...[
              Btn.pill('Walk me through', onTap: () => c.show(ReaderView.walk)),
              Btn.pill('Keep reading', onTap: () => c.show(ReaderView.code)),
            ],
          ],
        ),
      ],
    );
  }
}

class WalkView extends StatelessWidget {
  const WalkView({super.key, required this.c, required this.roomy});
  final ReaderController c;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final ink = c.store.pal.ink;
    return Column(
      children: [
        Expanded(
          child: Fill(
            children: [
              _Steps(ink: ink, paper: c.store.pal.paper, on: c.step, onTap: c.setStep),
              Text(pipelineSteps[c.step], style: txt(21, weight: 600, height: 1.25)),
            ],
          ),
        ),
        _Stage(
          c,
          roomy: roomy,
          ai: true,
          pose: c.playing ? MascotPose.speaking : MascotPose.idle,
          says: 'Step ${c.step + 1} of 4',
          actions: [
            Btn.pill('Next step', onTap: () => c.setStep(c.step + 1)),
            Btn.pill('Keep reading', onTap: () => c.show(ReaderView.code)),
          ],
        ),
      ],
    );
  }
}

class CodeView extends StatelessWidget {
  const CodeView({super.key, required this.c, required this.roomy});
  final ReaderController c;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: Fill(
            children: [
              Text(
                c.literal
                    ? 'Reading the code as written.'
                    : 'This loop reads normal text straight out, and pauses to explain everything else.',
                style: txt(22, weight: 800, height: 1.2),
              ),
              _CodeBox(c.store.pal, code),
            ],
          ),
        ),
        _Stage(
          c,
          roomy: roomy,
          ai: true,
          pose: c.playing ? MascotPose.speaking : MascotPose.idle,
          says: _aiSays,
          actions: [
            Btn.pill(c.literal ? 'Explain it' : 'Read the code', onTap: c.toggleLiteral),
            Btn.pill('Back to the book', onTap: () => c.show(ReaderView.read)),
          ],
        ),
      ],
    );
  }
}

/// A figure or code sample from the server, in the AI's words.
class ExplainView extends StatelessWidget {
  const ExplainView({super.key, required this.c, required this.roomy});
  final ReaderController c;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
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
              if (block?.image != null)
                _Picture(c, block!, roomy: roomy)
              else if (figure)
                Text('This book has no picture for this figure.', style: txt(15, weight: 700)),
              if (part != null) Text(part.label, style: txt(16, weight: 800)),
              Text(words, style: txt(19, weight: 600, height: 1.35)),
              if (code != null) _CodeBox(c.store.pal, code),
            ],
          ),
        ),
        _Stage(
          c,
          roomy: roomy,
          ai: true,
          pose: c.playing ? MascotPose.speaking : MascotPose.idle,
          says: _aiSays,
          actions: [
            if (figure && part == null && !c.busy)
              Btn.pill('Walk me through', onTap: () => c.live?.walkThrough()),
            Btn.pill('Keep reading', onTap: c.keepReading),
          ],
        ),
      ],
    );
  }
}

/// A figure's picture on a white card, as book diagrams are often dark lines on nothing.
/// A load that fails is tried again, then left to be tapped.
class _Picture extends StatefulWidget {
  const _Picture(this.c, this.block, {this.roomy = false});
  final ReaderController c;
  final Block block;
  final bool roomy;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  static const _waits = [1, 3, 6];
  var _attempt = 0;
  Timer? _again;

  String get _url => '${widget.c.store.prefs.server}${widget.block.image}';

  @override
  void didUpdateWidget(_Picture old) {
    super.didUpdateWidget(old);
    if (old.block.image == widget.block.image) return;
    _again?.cancel();
    _again = null;
    _attempt = 0;
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _retry() async {
    _again = null;
    await NetworkImage(_url).evict();
    if (mounted) setState(() => _attempt++);
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(20),
    child: ColoredBox(
      color: Colors.white,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        curve: const Cubic(.23, 1, .32, 1),
        // Leaves room for the words about it.
        constraints: BoxConstraints(
          maxHeight:
              MediaQuery.sizeOf(context).height *
              (widget.roomy
                  ? .46
                  : _short(context)
                  ? .22
                  : .32),
        ),
        width: double.infinity,
        child: Image.network(
          _url,
          key: ValueKey((_url, _attempt)),
          fit: BoxFit.contain,
          semanticLabel: 'Figure from the book',
          loadingBuilder: (context, child, progress) => progress == null
              ? child
              : const SizedBox(height: 120, child: Center(child: CircularProgressIndicator())),
          errorBuilder: (context, error, stack) {
            final waiting = _attempt < _waits.length;
            if (waiting) _again ??= Timer(Duration(seconds: _waits[_attempt]), _retry);
            return InkWell(
              onTap: () {
                _again?.cancel();
                _retry();
              },
              child: SizedBox(
                height: 90,
                child: Center(
                  child: Text(
                    waiting ? 'Loading the picture…' : 'Picture did not load. Tap to try again',
                    textAlign: TextAlign.center,
                    style: txt(15, color: Colors.black),
                  ),
                ),
              ),
            );
          },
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

class ListenView extends StatefulWidget {
  const ListenView({super.key, required this.c});
  final ReaderController c;

  @override
  State<ListenView> createState() => _ListenViewState();
}

class _ListenViewState extends State<ListenView> {
  ReaderController get c => widget.c;

  /// The answer is spoken while this screen is still up: once you have said something
  /// and the voice comes back, it stops claiming to listen until you speak again.
  var _spoke = false, _answering = false;
  var _voiceAt = DateTime(0);

  @override
  void initState() {
    super.initState();
    c.levels.addListener(_hear);
  }

  @override
  void dispose() {
    c.levels.removeListener(_hear);
    super.dispose();
  }

  void _hear() {
    final level = c.levels.value;
    if (level == null) return;
    var answering = _answering;
    final now = DateTime.now();
    if (level.model > 0) {
      _voiceAt = now;
      answering = _spoke;
    } else if (level.you > 0) {
      _spoke = true;
      // Not sooner: the gaps between its words let room noise through.
      if (now.difference(_voiceAt) > const Duration(milliseconds: 900)) answering = false;
    }
    if (answering != _answering) setState(() => _answering = answering);
  }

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
            spacing: live ? 24 : 40,
            children: [
              if (c.figure?.image == null)
                Mascot(
                  c.store,
                  _answering
                      ? MascotPose.speaking
                      : c.muted
                      ? MascotPose.idle
                      : MascotPose.listening,
                  width: 130,
                  // The usual arch is this page's own colour in the light theme.
                  back: c.store.pal.dark ? null : c.store.pal.paper,
                ),
              Text(
                _answering
                    ? 'Answering…'
                    : c.muted
                    ? 'Mic is off'
                    : "I'm listening",
                textAlign: TextAlign.center,
                style: txt(40, weight: 800, height: 1),
              ),
              if (c.figure case final figure? when figure.image != null) _Picture(c, figure),
              live
                  ? VoiceRing(levels: c.levels, size: 72, you: ink, model: ink, child: mic)
                  : Pulse(color: ink, child: mic),
              // Kept in place so the mic does not move when the answer starts.
              Visibility.maintain(
                visible: !_answering,
                child: Text('Ask your question.', textAlign: TextAlign.center, style: txt(20)),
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
  const AnswerView({super.key, required this.c, required this.roomy});
  final ReaderController c;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final answer = c.answer!;
    final ink = c.store.pal.ink;
    return Column(
      children: [
        Expanded(
          child: Fill(
            spacing: 14,
            children: [
              Text('“${answer.question}”', style: txt(23, weight: 800, height: 1.15)),
              if (c.figure case final figure? when figure.image != null) _Picture(c, figure, roomy: roomy),
              Text(answer.answer, style: txt(18)),
              Text(answer.source, style: txt(13, weight: 700)),
              // Shows the time left; the controller's timer does the resuming.
              TweenAnimationBuilder<double>(
                key: ValueKey((answer, c.playing)),
                tween: Tween(begin: 1, end: c.playing ? 0 : 1),
                duration: ReaderController.answerWait,
                builder: (context, value, _) => FractionallySizedBox(
                  widthFactor: value,
                  child: Container(
                    height: 8,
                    decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(4)),
                  ),
                ),
              ),
            ],
          ),
        ),
        _Stage(
          c,
          roomy: roomy,
          ai: true,
          pose: c.playing ? MascotPose.speaking : MascotPose.idle,
          back: c.store.pal.dark ? null : c.store.pal.paper,
          says: 'Say more, or stay quiet and the book continues.',
          actions: [
            Btn.pill(
              'Save',
              icon: Ph.bookmark,
              onTap: () {
                c.save();
                say(context, 'Saved to Memory');
              },
            ),
            // With the server, a web check is asked for aloud.
            if (!answer.fromWeb && c.live == null)
              Btn.pill("“What's the latest figure?”", onTap: c.searchWeb),
          ],
        ),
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
