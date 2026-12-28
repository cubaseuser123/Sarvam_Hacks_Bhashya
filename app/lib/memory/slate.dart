import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';

/// A school slate: a wooden frame around the writing surface, written on in chalk.
class Slate extends StatelessWidget {
  const Slate({
    super.key,
    required this.item,
    required this.color,
    required this.ink,
    this.written = true,
    this.full = false,
  });

  final MemoryItem item;
  final Color color, ink;

  /// Cards under the top one show a clean surface.
  final bool written;

  /// Everything on it, scrolling if need be, instead of a few lines.
  final bool full;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _Frame(color),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(30, 34, 30, 28),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 250),
          opacity: written ? 1 : 0,
          child: _Chalk(child: SizedBox.expand(child: _writing(context))),
        ),
      ),
    );
  }

  Widget _writing(BuildContext context) {
    TextStyle chalk(double size) => TextStyle(
      fontFamily: 'Kalam',
      fontSize: size,
      height: 1.3,
      color: ink,
      // A second faint stroke, the dusty edge a chalk line leaves.
      shadows: [Shadow(color: ink.withValues(alpha: .35), offset: const Offset(.8, .5))],
    );
    if (full) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 18,
          children: [
            Text(item.label, style: chalk(16)),
            Text(item.text, style: chalk(26)),
            Text(item.note, style: chalk(19)),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(item.label, style: chalk(16)),
        Flexible(
          child: LayoutBuilder(
            builder: (context, room) {
              final size = item.text.length > 80 ? 23.0 : 29.0;
              final line = MediaQuery.textScalerOf(context).scale(size) * 1.3;
              return Text(
                item.text,
                maxLines: (room.maxHeight / line).floor().clamp(1, 6),
                overflow: TextOverflow.ellipsis,
                style: chalk(size),
              );
            },
          ),
        ),
        Text(item.note, maxLines: 2, overflow: TextOverflow.ellipsis, style: chalk(15)),
      ],
    );
  }
}

/// Breaks up whatever is drawn under it with the grain of chalk.
class _Chalk extends StatelessWidget {
  const _Chalk({required this.child});
  final Widget child;

  static final ui.Image _grain = () {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 128, 128), Paint()..color = Colors.white);
    final speck = Paint()
      ..blendMode = BlendMode.dstOut
      ..color = const Color(0xB3000000);
    final random = Random(7);
    for (var i = 0; i < 2600; i++) {
      canvas.drawCircle(Offset(random.nextDouble() * 128, random.nextDouble() * 128), .65, speck);
    }
    return recorder.endRecording().toImageSync(128, 128);
  }();

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (_) =>
          ImageShader(_grain, TileMode.repeated, TileMode.repeated, Matrix4.identity().storage),
      child: child,
    );
  }
}

/// The wooden frame and the surface inside it, tinted by the card's own colour.
class _Frame extends CustomPainter {
  const _Frame(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const frame = 15.0;
    final wood = Color.lerp(color, const Color(0xFF7A4A24), .68)!;
    final dark = Color.lerp(wood, Colors.black, .35)!;
    final outer = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(20));
    final inner = RRect.fromRectAndRadius((Offset.zero & size).deflate(frame), const Radius.circular(8));

    canvas.drawShadow(Path()..addRRect(outer), Colors.black, 5, false);
    canvas.drawRRect(outer, Paint()..color = wood);

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..color = dark;
    // Grain along the four sides, then the joints at the corners.
    final random = Random(3);
    line.strokeWidth = .8;
    line.color = dark.withValues(alpha: .5);
    for (var i = 0; i < 5; i++) {
      final at = 3 + random.nextDouble() * (frame - 6);
      final from = 24 + random.nextDouble() * size.width * .3;
      canvas.drawLine(Offset(from, at), Offset(from + size.width * .4, at + .6), line);
      canvas.drawLine(
        Offset(size.width - from, size.height - at),
        Offset(size.width * .3, size.height - at),
        line,
      );
      final down = 24 + random.nextDouble() * size.height * .3;
      canvas.drawLine(Offset(at, down), Offset(at + .6, down + size.height * .35), line);
      canvas.drawLine(
        Offset(size.width - at, size.height - down),
        Offset(size.width - at, size.height * .3),
        line,
      );
    }
    line.strokeWidth = 1.4;
    line.color = dark;
    for (final corner in [
      (Offset.zero, const Offset(frame, frame)),
      (Offset(size.width, 0), Offset(size.width - frame, frame)),
      (Offset(0, size.height), Offset(frame, size.height - frame)),
      (Offset(size.width, size.height), Offset(size.width - frame, size.height - frame)),
    ]) {
      canvas.drawLine(Offset.lerp(corner.$1, corner.$2, .3)!, corner.$2, line);
    }
    canvas.drawRRect(outer.deflate(.7), line);
    // The hole a slate hangs from.
    canvas.drawCircle(Offset(size.width / 2, frame / 2), 3.6, Paint()..color = dark);

    canvas.drawRRect(inner, Paint()..color = color);
    canvas.save();
    canvas.clipRRect(inner);
    // Chalk dust left from earlier writing, and the frame's shade on the surface.
    final dust = Paint()..color = Colors.white.withValues(alpha: .16);
    for (var i = 0; i < 4; i++) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(random.nextDouble() * size.width, random.nextDouble() * size.height),
          width: size.width * (.25 + random.nextDouble() * .3),
          height: 22 + random.nextDouble() * 26,
        ),
        dust..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
      );
    }
    canvas.drawRRect(
      inner.shift(const Offset(0, 1)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = const Color(0x472A1446)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Frame old) => old.color != color;
}
