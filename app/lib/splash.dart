import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'data/models.dart';
import 'theme.dart';

/// How long the splash runs before it gives way to the app.
const _length = Duration(milliseconds: 2400);

/// Lies over the app while it starts: the mascot of the chosen voice says hello, then fades.
/// The app is built underneath, so the library is already loading. A tap skips it.
class Splash extends StatefulWidget {
  const Splash({super.key, required this.prefs, required this.pal, required this.child});
  final Prefs prefs;
  final Palette pal;
  final Widget child;

  @override
  State<Splash> createState() => _SplashState();
}

class _SplashState extends State<Splash> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: _length)..forward().then((_) => _leave());
  var _showing = true, _gone = false;

  void _leave() {
    if (mounted && _showing) setState(() => _showing = false);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    final still = MediaQuery.disableAnimationsOf(context);
    final girl = widget.prefs.voicePack == 'female';
    return Stack(
      children: [
        widget.child,
        if (!_gone)
          AnimatedOpacity(
            opacity: _showing ? 1 : 0,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOut,
            onEnd: () {
              if (!_showing) setState(() => _gone = true);
            },
            child: BlockSemantics(
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: pal.overPaper,
                child: GestureDetector(
                  onTap: _leave,
                  child: Material(
                    color: pal.paper,
                    child: SizedBox.expand(
                      child: AnimatedBuilder(
                        animation: _clock,
                        builder: (context, _) {
                          // Past the end, so a phone with animations off shows the finished picture.
                          final ms = still ? 10000.0 : _clock.value * _length.inMilliseconds;
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            spacing: 8,
                            children: [
                              SizedBox(
                                width: 280,
                                height: 308,
                                child: CustomPaint(
                                  painter: MascotPainter(pal: pal, girl: girl, ms: ms, still: still),
                                ),
                              ),
                              _Rise(
                                at: _ease(ms, 550, 500),
                                child: Text(
                                  'Bhashya',
                                  style: txt(44, weight: 800, height: 1, color: pal.ink),
                                ),
                              ),
                              _Rise(
                                at: _ease(ms, 700, 500),
                                child: Text('Your books, read aloud', style: txt(16, color: pal.ink)),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Rise extends StatelessWidget {
  const _Rise({required this.at, required this.child});
  final double at;
  final Widget child;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: at,
    child: Transform.translate(offset: Offset(0, 18 * (1 - at)), child: child),
  );
}

/// From 0 to 1 over [length] milliseconds starting at [from], fast then settling.
double _ease(double ms, double from, double length) =>
    const Cubic(.23, 1, .32, 1).transform(((ms - from) / length).clamp(0, 1));

/// There and back between 0 and 1, taking [half] milliseconds each way.
double _swing(double ms, double half) => (1 - math.cos(math.pi * math.max(ms, 0) / half)) / 2;

/// The cut-paper reader in its speaking pose, drawn on a 200 by 220 sheet.
class MascotPainter extends CustomPainter {
  const MascotPainter({required this.pal, required this.girl, required this.ms, this.still = false});
  final Palette pal;
  final bool girl, still;

  /// Time since it appeared.
  final double ms;

  static const _skin = Color(0xFFC98A60);
  static const _shade = Color(0xFFB5744C);
  static const _hair = Color(0xFF2A1C2E);
  static const _eye = Color(0xFF1E1626);
  static const _cheek = Color(0xFFE46A62);

  @override
  void paint(Canvas canvas, Size size) {
    final back = pal.dark ? pal.b : pal.c;
    final shirt = girl ? (pal.dark ? pal.e : pal.b) : (pal.dark ? pal.soft : pal.a);
    final play = pal.dark ? pal.e : pal.b;
    final cup = pal.dark ? pal.d : pal.e;
    final phone = pal.dark ? pal.deep : pal.ink;
    final paint = Paint();
    Paint fill(Color color) => paint
      ..style = PaintingStyle.fill
      ..color = color;
    Paint line(Color color, double width) => paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = color;
    void oval(double x, double y, double rx, double ry, Color color) =>
        canvas.drawOval(Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2), fill(color));
    void box(double x, double y, double w, double h, double r, Color color) =>
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)), fill(color));
    // Grows or squashes what [draw] draws about one point.
    void scaled(double x, double y, double sx, double sy, VoidCallback draw) {
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(sx, sy);
      canvas.translate(-x, -y);
      draw();
      canvas.restore();
    }

    canvas.scale(size.width / 200);

    // The arch behind.
    final grown = _ease(ms, 0, 600);
    scaled(100, 219, .9 + .1 * grown, .9 + .1 * grown, () {
      canvas.drawPath(
        Path()
          ..moveTo(16, 219)
          ..lineTo(16, 100)
          ..arcToPoint(const Offset(184, 100), radius: const Radius.circular(84))
          ..lineTo(184, 219)
          ..close(),
        fill(back.withValues(alpha: grown)),
      );
    });

    // Everyone in front of it rises together.
    final risen = _ease(ms, 150, 700);
    canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, risen));
    canvas.translate(0, 18 * (1 - risen));

    // The body sways as it talks, cut off level with the foot of the arch.
    canvas.save();
    canvas.clipRect(const Rect.fromLTRB(-20, -20, 220, 219));
    canvas.translate(100, 214);
    canvas.rotate(still ? 0 : (_swing(ms, 640) * 5 - 2.5) * math.pi / 180);
    canvas.translate(-100, -214);

    canvas.drawPath(
      girl
          ? (Path()
              ..moveTo(46, 92)
              ..cubicTo(40, 34, 76, 24, 104, 28)
              ..cubicTo(146, 26, 166, 54, 156, 96)
              ..lineTo(164, 150)
              ..quadraticBezierTo(146, 160, 130, 148)
              ..lineTo(126, 124)
              ..lineTo(74, 124)
              ..lineTo(70, 148)
              ..quadraticBezierTo(52, 160, 36, 150)
              ..close())
          : (Path()
              ..moveTo(54, 94)
              ..cubicTo(44, 44, 74, 30, 102, 32)
              ..cubicTo(140, 30, 160, 58, 146, 96)
              ..close()),
      fill(_hair),
    );
    canvas.drawPath(
      Path()
        ..moveTo(50, 232)
        ..lineTo(50, 172)
        ..quadraticBezierTo(50, 134, 100, 134)
        ..quadraticBezierTo(150, 134, 150, 172)
        ..lineTo(150, 232)
        ..close(),
      fill(shirt),
    );
    canvas.drawPath(
      Path()
        ..moveTo(86, 128)
        ..lineTo(114, 128)
        ..lineTo(114, 142)
        ..quadraticBezierTo(100, 154, 86, 142)
        ..close(),
      fill(_shade),
    );
    canvas.drawCircle(const Offset(100, 90), 46, fill(_skin));

    // Eyes, blinking once.
    final blink = !still && ms > 1350 && ms < 1500 ? .1 : 1.0;
    scaled(100, 90, 1, blink, () {
      for (final side in const [-1.0, 1.0]) {
        final x = 100 + side * 17;
        canvas.drawCircle(Offset(x, 90), 6, fill(_eye));
        canvas.drawCircle(Offset(x + 2.1, 87.9), 1.92, fill(const Color(0xFFFFFFFF)));
        if (girl) canvas.drawLine(Offset(x + side * 6, 88.2), Offset(x + side * 11, 85.2), line(_eye, 2.4));
      }
    });
    for (final x in const [74.0, 126.0]) {
      oval(x, 103, 7, 4.5, _cheek.withValues(alpha: .45));
    }
    // The talking mouth.
    final open = still ? 1.0 : .35 + .65 * _swing(ms, 320);
    scaled(100, 110, 1, open, () {
      oval(100, 110, 8, 8, _eye);
      oval(100, 114, 4.5, 3, _cheek);
    });

    canvas.drawPath(
      girl
          ? (Path()
              ..moveTo(54, 82)
              ..cubicTo(56, 46, 88, 36, 116, 42)
              ..cubicTo(138, 46, 150, 62, 148, 84)
              ..cubicTo(126, 80, 106, 68, 96, 54)
              ..cubicTo(88, 68, 72, 80, 54, 82)
              ..close())
          : (Path()
              ..moveTo(54, 76)
              ..cubicTo(50, 46, 74, 30, 102, 34)
              ..cubicTo(114, 18, 146, 22, 140, 40)
              ..cubicTo(152, 50, 154, 66, 148, 82)
              ..cubicTo(142, 66, 132, 60, 118, 58)
              ..cubicTo(98, 62, 74, 58, 62, 68)
              ..close()),
      fill(_hair),
    );
    if (girl) canvas.drawCircle(const Offset(142, 52), 9, fill(cup));

    // Headphones.
    canvas.drawPath(
      Path()
        ..moveTo(50, 90)
        ..cubicTo(50, 16, 150, 16, 150, 90),
      line(phone, 7),
    );
    for (final x in const [50.0, 150.0]) {
      box(x - 9, 75, 18, 32, 9, phone);
      box(x - 4.5, 82, 9, 18, 4.5, cup);
    }
    canvas.restore();

    // The phone in hand.
    box(126, 154, 30, 48, 7, phone);
    box(129.5, 159, 23, 36, 3, Palette.onA);
    canvas.drawPath(
      Path()
        ..moveTo(137, 170)
        ..lineTo(148, 177)
        ..lineTo(137, 184)
        ..close(),
      fill(play),
    );
    oval(130, 194, 10, 9, _skin);

    // What is being said.
    for (var i = 0; i < 3; i++) {
      final tall = still ? 1.0 : .35 + .65 * _swing(ms - i * 150, 500);
      scaled(163 + i * 10, 42, 1, tall, () => box(160 + i * 10, 30, 6, 24, 3, pal.ink));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(MascotPainter old) => old.ms != ms || old.girl != girl || old.pal != pal;
}
