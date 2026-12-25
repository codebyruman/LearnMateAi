import 'package:flutter/material.dart';

class AppTheme {
  // Core brand and surface palette
  static const Color background = Color(0xFF101426);
  static const Color surface = Color(0xFF191E32);
  static const Color surfaceElevated = Color(0xFF222943);
  static const Color border = Color(0xFF343B59);
  static const Color primary = Color(0xFF8B5CF6);
  static const Color secondary = Color(0xFF38BDF8);

  // Accent aliases (preserved for backwards compatibility)
  static const Color textPrimary = Color(0xFF8B5CF6);
  static const Color textSecondary = Color(0xFF38BDF8);

  // Readable dark-theme foreground and border tokens
  static const Color textMain = Color(0xFFF8FAFC);
  static const Color textMuted = Color(0xFF94A3B8);
  static const Color textSubtle = Color(0xFF64748B);
  static const Color borderSubtle = border;

  /// Shared deep-navy canvas with subtle upper purple/blue ambient wash.
  static BoxDecoration get ambientBackgroundDecoration => BoxDecoration(
        color: background,
        gradient: RadialGradient(
          center: const Alignment(-0.75, -0.85),
          radius: 1.35,
          colors: [
            primary.withValues(alpha: 0.11),
            secondary.withValues(alpha: 0.05),
            background,
          ],
          stops: const [0.0, 0.42, 1.0],
        ),
      );

  static ThemeData darkTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: background,
    cardColor: surface,
    dividerColor: border,
    appBarTheme: const AppBarTheme(
      backgroundColor: surfaceElevated,
      foregroundColor: textMain,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    colorScheme: const ColorScheme.dark(
      primary: primary,
      secondary: secondary,
      surface: surface,
      surfaceContainerHighest: surfaceElevated,
      outline: border,
      onPrimary: Colors.white,
      onSecondary: background,
      onSurface: textMain,
    ),
    focusColor: secondary.withValues(alpha: 0.25),
    textTheme: const TextTheme(
      headlineSmall: TextStyle(
        color: textMain,
        fontWeight: FontWeight.bold,
        letterSpacing: -0.3,
      ),
      titleMedium: TextStyle(
        color: textMain,
        fontWeight: FontWeight.w600,
      ),
      bodyMedium: TextStyle(
        color: textMuted,
        height: 1.45,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surfaceElevated,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: primary.withValues(alpha: 0.22),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? textMain : textMuted,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          color: selected ? primary : textMuted,
        );
      }),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
  );
}
