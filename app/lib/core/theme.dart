import 'package:flutter/material.dart';

/// Design tokens. Brand = lapis (the glazed-brick blue of the Ishtar Gate); everything else is clinical.
/// Status colours are deliberately separate from the brand. High (#FFCC00) and low (#E91E81) follow the
/// Yuwell alarm UI specification (SDK guide §4.3).
class GluColors {
  const GluColors({
    required this.canvas,
    required this.surface,
    required this.line,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.brand,
    required this.brandSoft,
    required this.onBrand,
    required this.inRange,
    required this.low,
    required this.veryLow,
    required this.high,
    required this.highText,
    required this.veryHigh,
    required this.inRangeText,
    required this.lowText,
    required this.veryHighText,
  });

  final Color canvas;
  final Color surface;
  final Color line;
  final Color ink;
  final Color inkSoft;
  final Color muted;
  final Color brand;
  final Color brandSoft;
  final Color onBrand;
  final Color inRange;
  final Color low;
  final Color veryLow;
  final Color high;

  /// #FFCC00 is too light for text on white; use this for high values written as text.
  final Color highText;
  final Color veryHigh;

  /// Status colours used as text. On light surfaces the fill colours fall below 4.5:1, so text uses darker shades.
  final Color inRangeText;
  final Color lowText;
  final Color veryHighText;

  Color get band => inRange.withAlpha(26);
  Color get bandEdge => inRange.withAlpha(90);

  static const light = GluColors(
    canvas: Color(0xFFF5F7FA),
    surface: Color(0xFFFFFFFF),
    line: Color(0xFFDFE5EE),
    ink: Color(0xFF0F1C3F),
    inkSoft: Color(0xFF42506E),
    muted: Color(0xFF667089),
    brand: Color(0xFF1B2D6B),
    brandSoft: Color(0xFFE7EBF6),
    onBrand: Color(0xFFFFFFFF),
    inRange: Color(0xFF138D80),
    low: Color(0xFFE91E81),
    veryLow: Color(0xFFA0114F),
    high: Color(0xFFFFCC00),
    highText: Color(0xFF8A6400),
    veryHigh: Color(0xFFE3741C),
    inRangeText: Color(0xFF117D72),
    lowText: Color(0xFFD61573),
    veryHighText: Color(0xFFAD5815),
  );

  static const dark = GluColors(
    canvas: Color(0xFF0A1128),
    surface: Color(0xFF111A36),
    line: Color(0xFF243259),
    ink: Color(0xFFEEF1F8),
    inkSoft: Color(0xFFB9C2DA),
    muted: Color(0xFF8592B2),
    brand: Color(0xFF9DB1F2),
    brandSoft: Color(0xFF1C2A57),
    onBrand: Color(0xFF0A1128),
    inRange: Color(0xFF3CC3B2),
    low: Color(0xFFFF4FA0),
    veryLow: Color(0xFFFF8CC0),
    high: Color(0xFFFFCC00),
    highText: Color(0xFFFFD84D),
    veryHigh: Color(0xFFFF9A4A),
    inRangeText: Color(0xFF3CC3B2),
    lowText: Color(0xFFFF4FA0),
    veryHighText: Color(0xFFFF9A4A),
  );

  static GluColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

/// Font family for the current language. Plex Arabic also carries Latin glyphs, so mixed text renders in one face.
String fontFamilyFor(String lang) => lang == 'en' ? 'Plex' : 'PlexArabic';

ThemeData buildTheme(Brightness brightness, String lang) {
  final c = brightness == Brightness.dark ? GluColors.dark : GluColors.light;
  final family = fontFamilyFor(lang);
  final fallback = lang == 'en' ? const ['PlexArabic'] : const ['Plex'];
  // Arabic script needs a touch more leading than Latin at the same size.
  final lh = lang == 'en' ? 1.4 : 1.55;

  TextStyle s(double size, FontWeight w, {double? height, Color? color, double spacing = 0}) => TextStyle(
        fontFamily: family,
        fontFamilyFallback: fallback,
        fontSize: size,
        fontWeight: w,
        height: height ?? lh,
        color: color ?? c.ink,
        letterSpacing: spacing,
      );

  final text = TextTheme(
    displayLarge: s(76, FontWeight.w300, height: 1.0, spacing: -2),
    displayMedium: s(48, FontWeight.w300, height: 1.05, spacing: -1),
    headlineMedium: s(26, FontWeight.w500, height: 1.25, spacing: -0.3),
    headlineSmall: s(21, FontWeight.w500, height: 1.3),
    titleLarge: s(18, FontWeight.w500, height: 1.35),
    titleMedium: s(16, FontWeight.w500),
    titleSmall: s(14, FontWeight.w500),
    bodyLarge: s(16, FontWeight.w400),
    bodyMedium: s(15, FontWeight.w400),
    bodySmall: s(13, FontWeight.w400, color: c.muted),
    labelLarge: s(15, FontWeight.w500, height: 1.2),
    labelMedium: s(13, FontWeight.w500, height: 1.2, color: c.inkSoft),
    labelSmall: s(12, FontWeight.w400, height: 1.2, color: c.muted),
  );

  final scheme = ColorScheme.fromSeed(seedColor: c.brand, brightness: brightness).copyWith(
    primary: c.brand,
    onPrimary: c.onBrand,
    secondary: c.inRange,
    surface: c.surface,
    onSurface: c.ink,
    error: c.low,
    outline: c.line,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.canvas,
    fontFamily: family,
    fontFamilyFallback: fallback,
    textTheme: text,
    dividerColor: c.line,
    dividerTheme: DividerThemeData(color: c.line, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: c.canvas,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.surface,
      indicatorColor: c.brandSoft,
      elevation: 0,
      height: 68,
      labelTextStyle: WidgetStatePropertyAll(text.labelSmall!.copyWith(color: c.inkSoft)),
      iconTheme: WidgetStatePropertyAll(IconThemeData(color: c.inkSoft, size: 24)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.brand,
        foregroundColor: c.onBrand,
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.brand,
        minimumSize: const Size(64, 52),
        side: BorderSide(color: c.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: c.brand, textStyle: text.labelLarge),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.brand, width: 1.6)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.surface,
      selectedColor: c.brandSoft,
      side: BorderSide(color: c.line),
      shape: const StadiumBorder(),
      labelStyle: text.labelMedium,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.inkSoft,
      titleTextStyle: text.bodyLarge,
      subtitleTextStyle: text.bodySmall,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.onBrand : null),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.brand : null),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: c.ink),
  );
}
