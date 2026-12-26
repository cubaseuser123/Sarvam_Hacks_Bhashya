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
    Color? reading,
    Color? bar,
    Color? picked,
    this.dark = false,
    this.covers,
  }) : hero = hero ?? a,
       panel = panel ?? paper,
       deep = deep ?? ink,
       reading = reading ?? a,
       bar = bar ?? ink,
       picked = picked ?? (dark ? e : c);

  /// [ink] is what is written on [paper]; [soft] is a quiet component on it.
  final Color a, b, c, d, e, ink, paper, soft;

  /// The resume card, the dialogs and sheets, and the darkest colour of the set.
  final Color hero, panel, deep;

  /// Behind the author's words, the bottom bar, and the tab marked on it.
  final Color reading, bar, picked;

  /// Dark pages with light components on them.
  final bool dark;

  /// Book cover colours, for a set whose card colours are too pale for them.
  final List<Color>? covers;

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

  /// Cream paper, deep teal and honey, after a sunlit wooden bookshelf.
  static const wood = Palette(
    Color(0xFF1F4E4A),
    Color(0xFFBFD8CC),
    Color(0xFFE9AE58),
    Color(0xFFF0D5BC),
    Color(0xFFC3D3DC),
    Color(0xFF173533),
    Color(0xFFF6EFE3),
    Color(0xFFEADFCD),
    panel: Color(0xFFFBF6EC),
    covers: _woodCovers,
  );

  static const _woodCovers = [
    Color(0xFF212A4D),
    Color(0xFFE8D3AA),
    Color(0xFF4A3663),
    Color(0xFF9E4630),
    Color(0xFF3F6B7D),
    Color(0xFFE9AE58),
  ];

  /// [wood] after sunset: honey takes over as the accent on a deep teal night.
  static const woodDark = Palette(
    Color(0xFFE9AE58),
    Color(0xFF2F5A4F),
    Color(0xFFE9AE58),
    Color(0xFF7A4534),
    Color(0xFF33506B),
    Color(0xFFF2E8D8),
    Color(0xFF101C1C),
    Color(0xFF21302F),
    hero: Color(0xFF1F4E4A),
    panel: Color(0xFF172827),
    deep: Color(0xFF0E1A1A),
    reading: Color(0xFF16403C),
    bar: Color(0xFF1D3533),
    picked: Color(0xFFE9AE58),
    dark: true,
    covers: _woodCovers,
  );

  /// Navy, gold and deep red, after a painted palace ceiling.
  static const royal = Palette(
    Color(0xFFE69D31),
    Color(0xFFDEA959),
    Color(0xFFE69D31),
    Color(0xFFF3E2BC),
    Color(0xFF8C0D10),
    Color(0xFFF6E7C6),
    Color(0xFF041B2A),
    Color(0xFF123C56),
    hero: Color(0xFF8C0D10),
    panel: Color(0xFF0A2938),
    deep: Color(0xFF041B2A),
    // A lighter navy than the page.
    reading: Color(0xFF083248),
    dark: true,
  );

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
