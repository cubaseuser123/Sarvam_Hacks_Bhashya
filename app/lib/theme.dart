import 'package:material_ui/material_ui.dart';

/// Colour roles. a = the author, b = the AI, c = you, d and e = extra books and cards.
class Palette {
  const Palette(this.a, this.b, this.c, this.d, this.e, this.ink, this.paper, this.soft);
  final Color a, b, c, d, e, ink, paper, soft;

  static const cool = Palette(
    Color(0xFF2457FF),
    Color(0xFF22D3EE),
    Color(0xFF6DFBC6),
    Color(0xFFCBB8FF),
    Color(0xFF93C8FF),
    Color(0xFF0A1247),
    Color(0xFFF2F7FF),
    Color(0xFFDBE8FF),
  );
  static const warm = Palette(
    Color(0xFFB8462F),
    Color(0xFFEE7445),
    Color(0xFFF6D268),
    Color(0xFFF8B9A6),
    Color(0xFFF3C692),
    Color(0xFF2A130D),
    Color(0xFFFDF6EE),
    Color(0xFFF2E3D6),
  );
}

/// Text style in the app font. Both axes are set because the fonts are variable.
TextStyle txt(double size, {int weight = 400, double height = 1.4, Color? color, double spacing = 0}) {
  return TextStyle(
    fontFamily: 'Bricolage',
    fontFamilyFallback: const ['Devanagari'],
    fontSize: size,
    height: height,
    color: color,
    letterSpacing: spacing,
    fontWeight: FontWeight.values[weight ~/ 100 - 1],
    fontVariations: [
      FontVariation('wght', weight.toDouble()),
      FontVariation('opsz', size.clamp(12, 96).toDouble()),
    ],
  );
}
