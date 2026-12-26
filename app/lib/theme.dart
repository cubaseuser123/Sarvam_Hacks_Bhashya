import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Colour roles. a = the main accent, b = the AI, c = you, d and e = extra books and cards.
class Palette {
  const Palette(
    this.a,
    this.b,
    this.c,
    this.d,
    this.e,
    this.ink,
    this.paper,
    this.soft, {
    Color? hero,
    Color? panel,
    Color? deep,
    this.dark = false,
  }) : hero = hero ?? a,
       panel = panel ?? paper,
       deep = deep ?? ink;

  /// [ink] is what is written on [paper]; [soft] is a quiet component on it.
  final Color a, b, c, d, e, ink, paper, soft;

  /// The resume card, the dialogs and sheets, and the darkest colour of the set.
  final Color hero, panel, deep;

  /// Dark pages with light components on them.
  final bool dark;

  /// Light text, on any dark fill.
  static const onA = Color(0xFFFFF6E6);

  /// The readable text colour on a filled [background].
  Color on(Color background) => background.computeLuminance() > .2 ? deep : onA;

  /// Outline of dialogs and sheets.
  Color get edge => dark ? b : ink;

  /// The faint fill behind secondary buttons.
  Color get wash => dark ? const Color(0x26F6E7C6) : const Color(0x240A0E32);

  /// Status bar icons over a [paper] page.
  SystemUiOverlayStyle get overPaper => dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;

  /// Teal water, moss, beige and lotus pink, after a painted lily pond.
  static const royal = Palette(
    Color(0xFFD3968C),
    Color(0xFFD3968C),
    Color(0xFF839958),
    Color(0xFFF7F4D5),
    Color(0xFFD3968C),
    Color(0xFFF7F4D5),
    Color(0xFF286775),
    Color(0xFF274B3D),
    hero: Color(0xFF274B3D),
    panel: Color(0xFF105666),
    deep: Color(0xFF08281B),
    dark: true,
  );

  /// The deeper water behind the author's words in [royal].
  static const royalReading = Color(0xFF105666);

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
  colorScheme:
      ColorScheme.fromSeed(
        seedColor: pal.a,
        brightness: pal.dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: pal.a,
        onPrimary: pal.on(pal.a),
        secondaryContainer: pal.wash,
        surface: pal.paper,
        onSurface: pal.ink,
        inverseSurface: pal.ink,
        onInverseSurface: pal.paper,
      ),
  fontFamily: 'Bricolage',
);
