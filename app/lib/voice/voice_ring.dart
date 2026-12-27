import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'voice.dart';

/// Bars around a round [child] that move with the real audio. Each new sound enters at
/// the top and flows down both sides; in silence they rest as a ring of dots.
class VoiceRing extends StatefulWidget {
  const VoiceRing({
    super.key,
    required this.levels,
    required this.size,
    required this.you,
    required this.model,
    required this.child,
    this.idle = 'Listening',
  });

  /// Null until the first reading, while the call is still being set up.
  final ValueListenable<Levels?> levels;

  /// The diameter of [child].
  final double size;

  /// The bar colour for each side.
  final Color you, model;

  /// Said under the ring when neither side is speaking.
  final String idle;
  final Widget child;

  @override
  State<VoiceRing> createState() => _VoiceRingState();
}

enum _Speaker { none, you, model }

class _VoiceRingState extends State<VoiceRing> with SingleTickerProviderStateMixin {
  static const _samples = 24;

  /// Readings a speaker is held for after going quiet, so the gaps between words do not flicker.
  static const _hold = 6;

  late final _step = AnimationController(vsync: this, duration: const Duration(milliseconds: 100));

  /// Newest first.
  var _history = List.filled(_samples, (level: 0.0, color: Colors.transparent));
  late var _before = _history;
  var _speaker = _Speaker.none;
  var _quiet = 0;

  @override
  void initState() {
    super.initState();
    widget.levels.addListener(_take);
  }

  @override
  void didUpdateWidget(VoiceRing old) {
    super.didUpdateWidget(old);
    if (old.levels == widget.levels) return;
    old.levels.removeListener(_take);
    widget.levels.addListener(_take);
  }

  void _take() {
    final now = widget.levels.value;
    if (now == null) return;
    setState(() {
      // The model wins a tie: the mic can pick up a little of the speaker.
      final heard = now.model > 0
          ? _Speaker.model
          : now.you > 0
          ? _Speaker.you
          : _Speaker.none;
      if (heard != _Speaker.none) {
        _speaker = heard;
        _quiet = 0;
      } else if (++_quiet > _hold) {
        _speaker = _Speaker.none;
      }
      final sample = heard == _Speaker.model
          ? (level: now.model, color: widget.model)
          : (level: now.you, color: widget.you);
      _before = _history;
      _history = [sample, ..._history.take(_samples - 1)];
    });
    MediaQuery.disableAnimationsOf(context) ? _step.value = 1 : _step.forward(from: 0);
  }

  @override
  void dispose() {
    widget.levels.removeListener(_take);
    _step.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ink = DefaultTextStyle.of(context).style.color!;
    final label = widget.levels.value == null
        ? 'Connecting…'
        : switch (_speaker) {
            _Speaker.you => "You're speaking",
            _Speaker.model => 'Speaking…',
            _Speaker.none => widget.idle,
          };
    // Room for the longest bar on both sides.
    final outer = widget.size * 1.6 + 16;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        SizedBox.square(
          dimension: outer,
          child: CustomPaint(
            painter: _Bars(_before, _history, _step, widget.size / 2, ink.withValues(alpha: .35)),
            child: Center(child: widget.child),
          ),
        ),
        Semantics(liveRegion: true, child: Text(label, style: txt(16, weight: 800))),
      ],
    );
  }
}

typedef _Sample = ({double level, Color color});

class _Bars extends CustomPainter {
  _Bars(this.from, this.to, this.t, this.inner, this.rest) : super(repaint: t);
  final List<_Sample> from, to;
  final Animation<double> t;

  /// The radius of the button inside, and the colour of a silent dot.
  final double inner;
  final Color rest;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    double at(int i) => from[i].level + (to[i].level - from[i].level) * t.value;

    // The halo that swells with the newest sound.
    final now = at(0);
    if (now > 0) {
      canvas.drawCircle(centre, inner + 4 + now * 10, Paint()..color = to.first.color.withValues(alpha: .25));
    }

    final paint = Paint()
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;
    final count = to.length * 2;
    final start = inner + 10;
    final longest = inner * .6;
    for (var i = 0; i < count; i++) {
      // Mirrored left and right, so both sides carry the same age of sound.
      final age = i < to.length ? i : count - 1 - i;
      final level = at(age);
      final angle = -pi / 2 + 2 * pi * (i + .5) / count;
      final direction = Offset(cos(angle), sin(angle));
      paint.color = level > .02 ? to[age].color : rest;
      canvas.drawLine(centre + direction * start, centre + direction * (start + .1 + level * longest), paint);
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.to != to || old.rest != rest;
}
