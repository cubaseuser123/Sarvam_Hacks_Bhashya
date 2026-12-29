import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../mascot.dart';
import '../theme.dart';
import '../widgets.dart';

/// One stop: the widget it lights up, the tab that shows behind, and what Bhashya says.
typedef TourStop = ({GlobalKey target, int tab, String title, String line});

/// The first-run walk through the tabs and the streak. Fills the screen, over everything.
class Tour extends StatefulWidget {
  const Tour({
    super.key,
    required this.store,
    required this.stops,
    required this.onTab,
    required this.onDone,
  });
  final AppStore store;
  final List<TourStop> stops;
  final ValueChanged<int> onTab;
  final VoidCallback onDone;

  @override
  State<Tour> createState() => _TourState();
}

class _TourState extends State<Tour> {
  var _at = 0;

  /// Where the lit widget is, in this overlay's own space. Null until it has been laid out.
  Rect? _hole;

  void _measure() {
    if (!mounted) return;
    final target = widget.stops[_at].target.currentContext?.findRenderObject() as RenderBox?;
    final self = context.findRenderObject() as RenderBox?;
    if (target == null || self == null || !target.attached) return;
    final hole = (target.localToGlobal(Offset.zero, ancestor: self) & target.size).inflate(4);
    if (hole != _hole) setState(() => _hole = hole);
  }

  void _next() {
    if (_at == widget.stops.length - 1) return widget.onDone();
    setState(() => _at++);
    widget.onTab(widget.stops[_at].tab);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final pal = widget.store.pal;
    final stop = widget.stops[_at];
    final last = _at == widget.stops.length - 1;
    final size = MediaQuery.sizeOf(context);
    final move = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 250);
    final hole = _hole;
    // The card sits on whichever side of the lit widget has the room.
    final below = hole != null && hole.center.dy < size.height / 2;

    return BlockSemantics(
      child: Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: Stack(
            fit: StackFit.expand,
            children: [
              TweenAnimationBuilder<Rect?>(
                tween: RectTween(end: hole ?? Rect.zero),
                duration: move,
                curve: const Cubic(.23, 1, .32, 1),
                builder: (context, rect, _) => CustomPaint(painter: _Spotlight(rect!, pal.c)),
              ),
              if (hole != null)
                Positioned(
                  left: 16,
                  right: 16,
                  top: below ? hole.bottom + 14 : null,
                  bottom: below ? null : size.height - hole.top + 14,
                  child: Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 16, 12, 10),
                      decoration: BoxDecoration(
                        color: pal.panel,
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(color: pal.edge, width: 3),
                      ),
                      child: DefaultTextStyle(
                        style: txt(16, color: pal.ink),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8,
                          children: [
                            Row(
                              spacing: 12,
                              children: [
                                Mascot(widget.store, MascotPose.speaking, width: 72),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    spacing: 4,
                                    children: [
                                      Text(stop.title, style: txt(22, weight: 800, height: 1.1)),
                                      Text(stop.line),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                Text('${_at + 1} of ${widget.stops.length}', style: txt(13)),
                                const Spacer(),
                                if (!last)
                                  Btn.pill(
                                    'Skip',
                                    color: Colors.transparent,
                                    fg: pal.ink,
                                    onTap: widget.onDone,
                                  ),
                                const SizedBox(width: 4),
                                Btn.pill(
                                  last ? 'Start reading' : 'Next',
                                  color: pal.a,
                                  fg: pal.on(pal.a),
                                  onTap: _next,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Darkens everything but [hole], and rings it.
class _Spotlight extends CustomPainter {
  const _Spotlight(this.hole, this.ring);
  final Rect hole;
  final Color ring;

  @override
  void paint(Canvas canvas, Size size) {
    final lit = RRect.fromRectAndRadius(hole, Radius.circular(hole.shortestSide / 2));
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRRect(lit),
      Paint()..color = const Color(0xCC000000),
    );
    if (!hole.isEmpty) {
      canvas.drawRRect(
        lit,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = ring,
      );
    }
  }

  @override
  bool shouldRepaint(_Spotlight old) => old.hole != hole || old.ring != ring;
}
