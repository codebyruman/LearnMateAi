import 'package:flutter/material.dart';

class AppTheme {
  // Core brand colors (preserved)
  static const Color background = Color(0xFF0B0D17);
  static const Color surface = Color(0xFF151827);
  static const Color surfaceElevated = Color(0xFF1C2135);
  static const Color primary = Color(0xFF8B5CF6);
  static const Color secondary = Color(0xFF38BDF8);

  // Accent aliases (preserved for backwards compatibility)
  static const Color textPrimary = Color(0xFF8B5CF6);
  static const Color textSecondary = Color(0xFF38BDF8);

  // Readable dark-theme foreground and border tokens
  static const Color textMain = Color(0xFFF8FAFC);
  static const Color textMuted = Color(0xFF94A3B8);
  static const Color textSubtle = Color(0xFF64748B);
  static const Color borderSubtle = Color(0x14FFFFFF);

  static ThemeData darkTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: background,
    colorScheme: const ColorScheme.dark(
      primary: primary,
      secondary: secondary,
      surface: surface,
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
      backgroundColor: surface,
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
