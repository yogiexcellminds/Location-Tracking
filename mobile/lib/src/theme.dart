import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const appName = 'Track Sales';

/// The same colours as in web/src/styles.css.
abstract final class Brand {
  static const navy = Color(0xFF0A162E);
  static const navyDeep = Color(0xFF070F21);
  static const navySoft = Color(0xFF102244);
  static const cyan = Color(0xFF22D3EE);
  static const blue = Color(0xFF2563EB);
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
    required this.cyan,
  });

  static Tones of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.light ? _light : _dark;

  static const _light = Tones._(
    good: (strong: Color(0xFF047857), soft: Color(0xFFDCFCE7)),
    warn: (strong: Color(0xFFB45309), soft: Color(0xFFFEF3C7)),
    bad: (strong: Color(0xFFBE123C), soft: Color(0xFFFEE2E2)),
    off: (strong: Color(0xFF475569), soft: Color(0xFFF1F5F9)),
    cyan: (strong: Color(0xFF0E7490), soft: Color(0xFFCFFAFE)),
  );
  static const _dark = Tones._(
    good: (strong: Color(0xFF6EE7B7), soft: Color(0xFF123B34)),
    warn: (strong: Color(0xFFFCD34D), soft: Color(0xFF43331A)),
    bad: (strong: Color(0xFFFDA4AF), soft: Color(0xFF4A1D2F)),
    off: (strong: Color(0xFFCBD5E1), soft: Color(0xFF1E2F52)),
    cyan: (strong: Color(0xFF67E8F9), soft: Color(0xFF123A52)),
  );

  final Tone good;
  final Tone warn;
  final Tone bad;
  final Tone off;
  final Tone cyan;
}

ThemeData appTheme(Brightness brightness) {
  final light = brightness == Brightness.light;
  final line = light ? const Color(0xFFE2E8F0) : const Color(0xFF24365A);
  final canvas = light ? const Color(0xFFF8FAFC) : Brand.navyDeep;
  final surface = light ? Colors.white : const Color(0xFF0F1D3A);
  final colors = ColorScheme.fromSeed(seedColor: Brand.blue, brightness: brightness).copyWith(
    primary: light ? Brand.blue : const Color(0xFF93BBFF),
    onPrimary: light ? Colors.white : Brand.navy,
    surface: canvas,
    onSurface: light ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
    onSurfaceVariant: light ? const Color(0xFF56647A) : const Color(0xFFA9B8D0),
    surfaceContainerHighest: light ? const Color(0xFFE2E8F0) : const Color(0xFF24365A),
    surfaceContainerHigh: surface,
    surfaceContainerLow: surface,
    outline: light ? const Color(0xFF94A3B8) : const Color(0xFF5B709A),
    outlineVariant: line,
    error: light ? const Color(0xFFBE123C) : const Color(0xFFFDA4AF),
  );
  final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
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
    appBarTheme: const AppBarTheme(
      backgroundColor: Brand.navy,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: true,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: light ? 1.5 : 0,
      shadowColor: const Color(0x330F172A),
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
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
    // Blue with white words in both looks.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Brand.blue,
        foregroundColor: Colors.white,
        minimumSize: const Size(64, 48),
        shape: rounded,
        textStyle: label,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: rounded,
        side: BorderSide(color: colors.primary),
        textStyle: label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 44),
        shape: rounded,
        textStyle: label.copyWith(fontSize: 14),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      height: 68,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 26,
          color: states.contains(WidgetState.selected) ? colors.primary : colors.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: 'Inter',
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: states.contains(WidgetState.selected) ? colors.primary : colors.onSurfaceVariant,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}
