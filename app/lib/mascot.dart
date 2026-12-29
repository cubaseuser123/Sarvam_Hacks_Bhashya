import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'data/store.dart';
import 'theme.dart';

/// What the reader is doing. [loading] is reading while something is fetched.
enum MascotPose { idle, loading, reading, listening, speaking, happy, sad }

/// From 0 to 1 over [length] milliseconds starting at [from], fast then settling.
double ease(double ms, double from, double length) =>
    const Cubic(.23, 1, .32, 1).transform(((ms - from) / length).clamp(0, 1));

/// There and back between 0 and 1, taking [half] milliseconds each way.
double _swing(double ms, double half) => (1 - math.cos(math.pi * math.max(ms, 0) / half)) / 2;

/// The mascot of the chosen voice, moving for as long as it is on screen.
class Mascot extends StatefulWidget {
  const Mascot(this.store, this.pose, {super.key, required this.width, this.back});
  final AppStore store;
  final MascotPose pose;
  final double width;

  /// The arch behind, for a page whose colour would swallow the usual one.
  final Color? back;

  @override
  State<Mascot> createState() => _MascotState();
}

class _MascotState extends State<Mascot> with SingleTickerProviderStateMixin {
  static const _length = Duration(hours: 1);
  late final _clock = AnimationController(vsync: this, duration: _length);
  var _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) {
      _clock.stop();
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    height: widget.width * 1.1,
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: _clock,
        builder: (context, _) => CustomPaint(
          painter: MascotPainter(
            pal: widget.store.pal,
            girl: widget.store.prefs.voicePack == 'female',
            pose: widget.pose,
            back: widget.back,
            ms: _clock.value * _length.inMilliseconds,
            still: _still,
          ),
        ),
      ),
    ),
  );
}

/// The mascot standing in a tab's corner, over whatever is there. Taps go through her,
/// except on [badge]. Goes in a [Stack].
class Buddy extends StatelessWidget {
  const Buddy(this.store, {super.key, this.badge, this.width = 80});
  final AppStore store;
  final Widget? badge;
  final double width;

  @override
  Widget build(BuildContext context) => Positioned(
    right: 6,
    bottom: 0,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ?badge,
        IgnorePointer(
          child: ExcludeSemantics(child: Mascot(store, MascotPose.idle, width: width)),
        ),
      ],
    ),
  );
}

/// The cut-paper reader, drawn on a 200 by 220 sheet.
class MascotPainter extends CustomPainter {
  const MascotPainter({
    required this.pal,
    required this.girl,
    required this.ms,
    this.pose = MascotPose.speaking,
    this.back,
    this.intro = false,
    this.still = false,
  });
  final Palette pal;
  final bool girl, still;
  final MascotPose pose;
  final Color? back;

  /// Whether it arrives, as on the splash, or is simply there.
  final bool intro;

  /// Time since it appeared.
  final double ms;

  static const _skin = Color(0xFFC98A60);
  static const _shade = Color(0xFFB5744C);
  static const _hair = Color(0xFF2A1C2E);
  static const _eye = Color(0xFF1E1626);
  static const _cheek = Color(0xFFE46A62);
  static const _tear = Color(0xFF8FD3FF);
  static const _leaf = Color(0xFFF0E2C4);
  static const _ink = Color(0xFFB9A888);

  @override
  void paint(Canvas canvas, Size size) {
    final shirt = girl ? (pal.dark ? pal.e : pal.b) : (pal.dark ? pal.soft : pal.a);
    final play = pal.dark ? pal.e : pal.b;
    final cup = pal.dark ? pal.d : pal.e;
    final phone = pal.dark ? pal.deep : pal.ink;
    final book = pose == MascotPose.reading || pose == MascotPose.loading;
    final shut = pose == MascotPose.listening || pose == MascotPose.happy;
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
    final grown = intro ? ease(ms, 0, 600) : 1.0;
    final arch = back ?? (pal.dark ? pal.b : pal.c);
    scaled(100, 219, .9 + .1 * grown, .9 + .1 * grown, () {
      canvas.drawPath(
        Path()
          ..moveTo(16, 219)
          ..lineTo(16, 100)
          ..arcToPoint(const Offset(184, 100), radius: const Radius.circular(84))
          ..lineTo(184, 219)
          ..close(),
        fill(arch.withValues(alpha: grown)),
      );
    });

    // Everyone in front of it rises together.
    final risen = intro ? ease(ms, 150, 700) : 1.0;
    if (risen < 1) {
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, risen));
    } else {
      canvas.save();
    }
    canvas.translate(0, 18 * (1 - risen));

    // The body sways, cut off level with the foot of the arch.
    final (half, lean) = switch (pose) {
      MascotPose.speaking => (640.0, 2.5),
      MascotPose.listening => (1100.0, 2.5),
      MascotPose.happy => (420.0, 3.5),
      MascotPose.idle => (2200.0, 1.5),
      MascotPose.reading || MascotPose.loading => (2600.0, .8),
      MascotPose.sad => (1500.0, 1.6),
    };
    canvas.save();
    canvas.clipRect(const Rect.fromLTRB(-20, -20, 220, 219));
    if (pose == MascotPose.happy && !still) canvas.translate(0, -7 * _swing(ms, 210));
    canvas.translate(100, 214);
    canvas.rotate(still ? 0 : (_swing(ms, half) * 2 - 1) * lean * math.pi / 180);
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

    if (shut) {
      for (final x in const [83.0, 117.0]) {
        canvas.drawPath(
          Path()
            ..moveTo(x - 7, 91)
            ..quadraticBezierTo(x, 82, x + 7, 91),
          line(_eye, 3.2),
        );
      }
    } else if (pose == MascotPose.sad) {
      // Big wet eyes under worried brows, and tears that keep coming.
      for (final side in const [-1.0, 1.0]) {
        final x = 100 + side * 17;
        canvas.drawLine(Offset(x + side * 9, 80), Offset(x - side * 5, 73), line(_hair, 3.2));
        canvas.drawCircle(Offset(x, 91), 7.5, fill(_eye));
        canvas.drawCircle(Offset(x + 2.5, 88), 3, fill(const Color(0xFFFFFFFF)));
        canvas.drawCircle(Offset(x - 2.8, 94), 1.6, fill(const Color(0xFFFFFFFF)));
        oval(x, 99, 8.5, 3, _tear.withValues(alpha: .85));
        for (final late in const [0.0, 650.0]) {
          final t = still ? .45 : ((ms + late + side * 180) % 1300) / 1300;
          final y = 101 + 40 * t * t, fade = t < .75 ? 1.0 : (1 - t) / .25;
          canvas.drawPath(
            Path()
              ..moveTo(x + side * 3, y - 6)
              ..quadraticBezierTo(x + side * 3 + 6, y + 3, x + side * 3, y + 4)
              ..quadraticBezierTo(x + side * 3 - 6, y + 3, x + side * 3, y - 6),
            fill(_tear.withValues(alpha: fade)),
          );
        }
      }
    } else {
      // Blinks now and then; on the splash just once.
      final at = intro ? ms - 1350 : ms % 4200 - 3900;
      final blink = !still && at > 0 && at < 150 ? .1 : 1.0;
      // Reading runs the eyes along the line; idle they wander.
      var dx = 0.0, dy = 0.0;
      if (!still && book) {
        final t = ms % 2600 / 2600;
        dx =
            -3 +
            6 *
                (t < .7
                    ? Curves.easeInOut.transform(((t - .12) / .58).clamp(0, 1))
                    : 1 - Curves.easeInOut.transform(((t - .82) / .18).clamp(0, 1)));
        dy = 3;
      } else if (!still && pose == MascotPose.idle) {
        final t = ms % 7000;
        if (t > 2000 && t < 3600) dx = -2.5;
        if (t > 4600 && t < 5600) dx = 2.5;
      }
      scaled(100, 90, 1, blink, () {
        for (final side in const [-1.0, 1.0]) {
          final x = 100 + side * 17 + dx;
          canvas.drawCircle(Offset(x, 90 + dy), 6, fill(_eye));
          canvas.drawCircle(Offset(x + 2.1, 87.9 + dy), 1.92, fill(const Color(0xFFFFFFFF)));
          if (girl) {
            canvas.drawLine(
              Offset(x + side * 6, 88.2 + dy),
              Offset(x + side * 11, 85.2 + dy),
              line(_eye, 2.4),
            );
          }
        }
      });
    }
    for (final x in const [74.0, 126.0]) {
      oval(x, 103, 7, 4.5, _cheek.withValues(alpha: .45));
    }

    switch (pose) {
      case MascotPose.speaking:
        final open = still ? 1.0 : .35 + .65 * _swing(ms, 320);
        scaled(100, 110, 1, open, () {
          oval(100, 110, 8, 8, _eye);
          oval(100, 114, 4.5, 3, _cheek);
        });
      case MascotPose.sad:
        final shake = still ? 0.0 : (_swing(ms, 130) - .5) * 2.4;
        canvas.drawPath(
          Path()
            ..moveTo(90, 115)
            ..quadraticBezierTo(95, 107 + shake, 100, 109)
            ..quadraticBezierTo(105, 107 - shake, 110, 115),
          line(_eye, 3.2),
        );
      case MascotPose.happy:
        canvas.drawPath(
          Path()
            ..moveTo(88, 104)
            ..lineTo(112, 104)
            ..arcToPoint(const Offset(88, 104), radius: const Radius.circular(12))
            ..close(),
          fill(_eye),
        );
        oval(100, 112, 5.5, 3, _cheek);
      default:
        canvas.drawPath(
          Path()
            ..moveTo(91, 106)
            ..quadraticBezierTo(100, 115, 109, 106),
          line(_eye, 3.2),
        );
    }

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

    if (book) {
      final cover = pal.dark ? pal.e : (girl ? pal.a : pal.b);
      canvas.drawPath(
        Path()
          ..moveTo(42, 164)
          ..relativeQuadraticBezierTo(30, -10, 58, 4)
          ..relativeQuadraticBezierTo(28, -14, 58, -4)
          ..relativeLineTo(0, 40)
          ..relativeQuadraticBezierTo(-30, -8, -58, 6)
          ..relativeQuadraticBezierTo(-28, -14, -58, -6)
          ..close(),
        fill(cover),
      );
      canvas.drawPath(
        Path()
          ..moveTo(48, 165)
          ..relativeQuadraticBezierTo(28, -8, 52, 5)
          ..relativeLineTo(0, 34)
          ..relativeQuadraticBezierTo(-24, -11, -52, -5)
          ..close()
          ..moveTo(152, 165)
          ..relativeQuadraticBezierTo(-28, -8, -52, 5)
          ..relativeLineTo(0, 34)
          ..relativeQuadraticBezierTo(24, -11, 52, -5)
          ..close(),
        fill(Palette.onA),
      );
      for (final (x, y, lift) in const [
        (58.0, 176.0, -4.0),
        (58.0, 185.0, -4.0),
        (110.0, 179.0, -7.0),
        (110.0, 188.0, -7.0),
      ]) {
        canvas.drawPath(
          Path()
            ..moveTo(x, y)
            ..relativeQuadraticBezierTo(16, lift, 32, lift < -5 ? -3 : 3),
          line(_ink, 2.4),
        );
      }
      // A page turning over, more often while something is being fetched.
      final every = pose == MascotPose.loading ? 1500.0 : 3800.0;
      final turn = still ? 0.0 : ((ms % every - (every - 700)) / 700).clamp(0.0, 1.0);
      if (turn > 0 && turn < 1) {
        scaled(100, 170, 1 - 2 * Curves.easeInOut.transform(turn), 1, () {
          canvas.drawPath(
            Path()
              ..moveTo(100, 170)
              ..relativeQuadraticBezierTo(24, -13, 46, -6)
              ..relativeLineTo(0, 32)
              ..relativeQuadraticBezierTo(-23, -6, -46, 8)
              ..close(),
            fill(_leaf),
          );
        });
      }
      for (final x in const [44.0, 156.0]) {
        oval(x, 188, 9, 11, _skin);
      }
    } else if (pose != MascotPose.sad) {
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
    }

    switch (pose) {
      // What is being said.
      case MascotPose.speaking:
        for (var i = 0; i < 3; i++) {
          final tall = still ? 1.0 : .35 + .65 * _swing(ms - i * 150, 500);
          scaled(163 + i * 10, 42, 1, tall, () => box(160 + i * 10, 30, 6, 24, 3, pal.ink));
        }
      // What is being heard: arcs going out from both ears.
      case MascotPose.listening:
        // Over the arch, so they take its contrast rather than the page's.
        final ring = back == null ? phone : pal.ink;
        for (final side in const [-1.0, 1.0]) {
          for (final (i, from, reach, tall) in const [(0, 62.0, 9.0, 13.0), (1, 73.0, 10.0, 20.0)]) {
            final t = still ? .3 : (ms - i * 250) % 1400 / 1400;
            final seen = t < .3 ? t / .3 : 1 - (t - .3) / .7;
            final x = 100 + side * from, grow = .85 + .27 * t;
            scaled(x, 90, grow, grow, () {
              canvas.drawPath(
                Path()
                  ..moveTo(x, 90 - tall)
                  ..quadraticBezierTo(x + side * reach, 90, x, 90 + tall),
                line(ring.withValues(alpha: seen), 4),
              );
            });
          }
        }
      // Waiting on something.
      case MascotPose.loading:
        for (var i = 0; i < 3; i++) {
          final up = still ? 0.0 : math.max(0.0, math.sin((ms / 1100 - i * .15) * 2 * math.pi));
          canvas.drawCircle(
            Offset(162 + i * 13, 40 - 9 * up),
            5,
            fill(pal.dark || back != null ? pal.ink : Palette.onA),
          );
        }
      case MascotPose.happy:
        for (final (x, y, r, late) in const [
          (22.0, 44.0, 12.0, 0.0),
          (178.0, 36.0, 15.0, 300.0),
          (186.0, 108.0, 9.0, 600.0),
        ]) {
          final grow = still ? 1.0 : .4 + .6 * _swing(ms - late, 450);
          scaled(x, y, grow, grow, () {
            canvas.drawPath(
              Path()
                ..moveTo(x, y - r)
                ..quadraticBezierTo(x, y, x + r, y)
                ..quadraticBezierTo(x, y, x, y + r)
                ..quadraticBezierTo(x, y, x - r, y)
                ..quadraticBezierTo(x, y, x, y - r),
              fill(pal.ink),
            );
          });
        }
      default:
        break;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(MascotPainter old) =>
      old.ms != ms || old.girl != girl || old.pal != pal || old.pose != pose || old.back != back;
}
