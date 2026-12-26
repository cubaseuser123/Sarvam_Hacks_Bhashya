import 'package:material_ui/material_ui.dart';

/// Colour roles. a = the author, b = the AI, c = you, d and e = extra books and cards.
class Palette {
  const Palette(this.a, this.b, this.c, this.d, this.e, this.ink, this.paper, this.soft);
  final Color a, b, c, d, e, ink, paper, soft;

  /// Text on [a], the author's colour.
  static const onA = Color(0xFFFFF6E6);

  static const saffron = Palette(
    Color(0xFFC4381A),
    Color(0xFFFFA62B),
    Color(0xFFFFD04A),
    Color(0xFFF7A1BD),
    Color(0xFF8ED3BD),
    Color(0xFF2A1446),
    Color(0xFFFFF6E6),
    Color(0xFFFFE6BD),
  );
  static const peacock = Palette(
    Color(0xFF0B5F78),
    Color(0xFFFF9433),
    Color(0xFFFFD04A),
    Color(0xFFF7A1BD),
    Color(0xFF8ED3BD),
    Color(0xFF14213D),
    Color(0xFFFFF6E6),
    Color(0xFFFFE6BD),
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

/// Material parts the app does not draw itself (dialogs, cursor, barriers) take these colours.
ThemeData appTheme(Palette pal) => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: pal.a).copyWith(
    primary: pal.a,
    onPrimary: Palette.onA,
    surface: pal.paper,
    onSurface: pal.ink,
    inverseSurface: pal.ink,
    onInverseSurface: Palette.onA,
  ),
  fontFamily: 'Bricolage',
);
