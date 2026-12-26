import 'dart:math';

import 'package:material_ui/material_ui.dart';

bool _still(BuildContext context) => MediaQuery.disableAnimationsOf(context);

/// Sound bars. They move while [playing].
class Eq extends StatefulWidget {
  const Eq({super.key, required this.color, required this.playing});
  final Color color;
  final bool playing;

  @override
  State<Eq> createState() => _EqState();
}

class _EqState extends State<Eq> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 2));

  @override
  Widget build(BuildContext context) {
    final run = widget.playing && !_still(context);
    if (run && !_c.isAnimating) _c.repeat();
    if (!run) _c.stop();
    return ExcludeSemantics(
      child: SizedBox(
        height: 28,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 2,
            children: [
              for (var i = 0; i < 9; i++)
                Container(
                  width: 4,
                  height: 6 + 22 * sin(pi * ((_c.value + i * .17) % 1)),
                  decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(2)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }
}

/// A ring that spreads out from a round button.
class Pulse extends StatefulWidget {
  const Pulse({super.key, required this.child, required this.color});
  final Widget child;
  final Color color;

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  Widget build(BuildContext context) {
    if (!_still(context) && !_c.isAnimating) _c.repeat();
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) => DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: widget.color.withValues(alpha: .45 * (1 - _c.value)),
              spreadRadius: 40 * _c.value,
            ),
          ],
        ),
        child: child,
      ),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }
}

/// A new screen colour floods up from the mic.
class Flood extends CustomClipper<Path> {
  Flood(this.t);
  final double t;

  @override
  Path getClip(Size size) {
    final centre = Offset(size.width / 2, size.height * .92);
    return Path()..addOval(Rect.fromCircle(center: centre, radius: size.longestSide * 1.2 * t));
  }

  @override
  bool shouldReclip(Flood old) => old.t != t;
}
