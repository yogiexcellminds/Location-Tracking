import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const appName = 'Track Sales';

/// The colours of the app: charcoal, golden amber and warm cream.
abstract final class Brand {
  static const charcoal = Color(0xFF1C1C1E);
  static const charcoalDeep = Color(0xFF141416);
  static const charcoalSoft = Color(0xFF27272A);

  /// Too light for words on white or cream. Words on it are always charcoal.
  static const amber = Color(0xFFFBBF24);
  static const cream = Color(0xFFF6F5F0);
}

/// A colour that is readable as text, and the soft one behind it.
typedef Tone = ({Color strong, Color soft});

/// Colours with a meaning, for the light or dark look of the phone.
class Tones {
  const Tones._({
    required this.good,
    required this.warn,
    required this.bad,
    required this.off,
    required this.accent,
  });

  static Tones of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.light ? _light : _dark;

  static const _light = Tones._(
    good: (strong: Color(0xFF15803D), soft: Color(0xFFDCFCE7)),
    warn: (strong: Color(0xFFB45309), soft: Color(0xFFFEF3C7)),
    bad: (strong: Color(0xFFB91C1C), soft: Color(0xFFFEE2E2)),
    off: (strong: Color(0xFF52525B), soft: Color(0xFFF4F4F5)),
    accent: (strong: Brand.charcoal, soft: Color(0xFFFEF3C7)),
  );
  static const _dark = Tones._(
    good: (strong: Color(0xFF86EFAC), soft: Color(0xFF163823)),
    warn: (strong: Color(0xFFFCD34D), soft: Color(0xFF43331A)),
    bad: (strong: Color(0xFFFCA5A5), soft: Color(0xFF4A1D1F)),
    off: (strong: Color(0xFFD4D4D8), soft: Color(0xFF3F3F46)),
    accent: (strong: Brand.amber, soft: Color(0xFF3A2F14)),
  );

  final Tone good;
  final Tone warn;
  final Tone bad;
  final Tone off;

  /// Marks something without a meaning of its own.
  final Tone accent;
}

ThemeData appTheme(Brightness brightness) {
  final light = brightness == Brightness.light;
  final line = light ? const Color(0xFFE5E4DE) : const Color(0xFF3F3F46);
  final canvas = light ? Brand.cream : Brand.charcoalDeep;
  final surface = light ? Colors.white : Brand.charcoal;
  final primary = light ? Brand.charcoal : Brand.amber;
  final onPrimary = light ? Colors.white : Brand.charcoal;
  final soft = light ? const Color(0xFFFEF3C7) : const Color(0xFF3A2F14);
  final onSurface = light ? const Color(0xFF18181B) : const Color(0xFFF4F4F5);
  final colors = ColorScheme.fromSeed(seedColor: Brand.amber, brightness: brightness).copyWith(
    primary: primary,
    onPrimary: onPrimary,
    primaryContainer: soft,
    onPrimaryContainer: onSurface,
    secondary: primary,
    onSecondary: onPrimary,
    secondaryContainer: soft,
    onSecondaryContainer: onSurface,
    surface: canvas,
    onSurface: onSurface,
    // Slightly darker than on white, to be readable on cream too.
    onSurfaceVariant: light ? const Color(0xFF6A6A73) : const Color(0xFFA1A1AA),
    surfaceContainerHighest: light ? const Color(0xFFEFEEE8) : const Color(0xFF3F3F46),
    surfaceContainerHigh: surface,
    surfaceContainer: surface,
    surfaceContainerLow: surface,
    surfaceContainerLowest: surface,
    surfaceTint: Colors.transparent,
    inverseSurface: light ? Brand.charcoal : const Color(0xFFF4F4F5),
    onInverseSurface: light ? Colors.white : Brand.charcoal,
    inversePrimary: light ? Brand.amber : Brand.charcoal,
    outline: light ? const Color(0xFF8E8E96) : const Color(0xFF71717A),
    outlineVariant: line,
    error: light ? const Color(0xFFB91C1C) : const Color(0xFFFCA5A5),
  );
  const rounded = StadiumBorder();
  const label = TextStyle(fontFamily: 'Inter', fontSize: 15, fontWeight: FontWeight.w600);
  final base = ThemeData(colorScheme: colors, fontFamily: 'Inter');
  final text = base.textTheme;
  return base.copyWith(
    scaffoldBackgroundColor: canvas,
    dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
    textTheme: text.copyWith(
      headlineSmall: text.headlineSmall?.copyWith(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0),
      bodyLarge: text.bodyLarge?.copyWith(letterSpacing: 0),
      bodyMedium: text.bodyMedium?.copyWith(letterSpacing: 0),
      bodySmall: text.bodySmall?.copyWith(letterSpacing: 0),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: canvas,
      foregroundColor: onSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: true,
      systemOverlayStyle: light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: onSurface,
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: line),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: colors.onSurface,
      ),
    ),
    // Amber with charcoal words in both looks.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Brand.amber,
        foregroundColor: Brand.charcoal,
        minimumSize: const Size(64, 52),
        shape: rounded,
        textStyle: label,
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Brand.amber,
      foregroundColor: Brand.charcoal,
      elevation: 2,
      shape: rounded,
      extendedTextStyle: label,
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: rounded,
        side: BorderSide(color: colors.outline),
        textStyle: label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 44),
        shape: rounded,
        textStyle: label.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}
