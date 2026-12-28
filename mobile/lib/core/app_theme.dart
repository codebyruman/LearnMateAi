import 'package:flutter/material.dart';

/// Centralized Option B ("Warm Scholar Light") Material 3 theme & tokens.
class AppTheme {
  // Core Option B light canvas & surface hierarchy
  static const Color background = Color(0xFFFFFFFF);
  static const Color readerCanvas = Color(0xFFF8FAFC);
  static const Color surface = Color(0xFFF8FAFC);
  static const Color surfaceElevated = Color(0xFFFFFFFF);
  static const Color surfaceMuted = Color(0xFFF1F5F9);
  static const Color border = Color(0xFFE2E8F0);
  static const Color borderStrong = Color(0xFFCBD5E1);
  static const Color borderSubtle = border;

  // Brand & semantic accents
  static const Color primary = Color(0xFFF97316);
  static const Color primarySoft = Color(0xFFFFEDD5);
  static const Color peachTrack = Color(0xFFFFF1E6);
  static const Color secondary = Color(0xFF0284C7);
  static const Color violetAccent = Color(0xFF7C3AED);
  static const Color success = Color(0xFF16A34A);
  static const Color warning = Color(0xFFD97706);
  static const Color danger = Color(0xFFDC2626);

  // Pastel study card fills & borders
  static const Color pastelPeach = Color(0xFFFFF7ED);
  static const Color pastelPeachBorder = Color(0xFFFED7AA);
  static const Color pastelMint = Color(0xFFECFDF5);
  static const Color pastelMintBorder = Color(0xFFD1FAE5);
  static const Color pastelLavender = Color(0xFFF5F3FF);
  static const Color pastelLavenderBorder = Color(0xFFE9D5FF);
  static const Color pastelSky = Color(0xFFEFF6FF);
  static const Color pastelSkyBorder = Color(0xFFDBEAFE);
  static const Color pastelAmber = Color(0xFFFEFCE8);
  static const Color pastelAmberBorder = Color(0xFFFEF08A);

  // Cold-launch 3D MP4 splash backdrop (preserved dark indigo to match video)
  static const Color splashBackground = Color(0xFF101426);
  static const Color splashSurface = Color(0xFF191E32);

  // Compatibility accent aliases
  static const Color textPrimary = primary;
  static const Color textSecondary = secondary;

  // High-contrast ink & muted text tokens
  static const Color textMain = Color(0xFF1E293B);
  static const Color textBody = Color(0xFF334155);
  static const Color textMuted = Color(0xFF64748B);
  static const Color textSubtle = Color(0xFF94A3B8);

  /// Clean white canvas with whisper-soft top-right warm peach / sky glow.
  static BoxDecoration get ambientBackgroundDecoration => BoxDecoration(
        color: background,
        gradient: RadialGradient(
          center: const Alignment(0.85, -0.85),
          radius: 1.35,
          colors: [
            primary.withValues(alpha: 0.06),
            secondary.withValues(alpha: 0.03),
            background,
          ],
          stops: const [0.0, 0.45, 1.0],
        ),
      );

  /// Dark studio backdrop dedicated to the 3D MP4 splash screen.
  static BoxDecoration get splashBackdropDecoration => BoxDecoration(
        color: splashBackground,
        gradient: RadialGradient(
          center: const Alignment(-0.75, -0.85),
          radius: 1.35,
          colors: [
            const Color(0xFF8B5CF6).withValues(alpha: 0.14),
            const Color(0xFF38BDF8).withValues(alpha: 0.06),
            splashBackground,
          ],
          stops: const [0.0, 0.42, 1.0],
        ),
      );

  static ThemeData lightTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    scaffoldBackgroundColor: background,
    cardColor: surface,
    dividerColor: border,
    appBarTheme: const AppBarTheme(
      backgroundColor: background,
      foregroundColor: textMain,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: textMain,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
    ),
    colorScheme: const ColorScheme.light(
      primary: primary,
      secondary: secondary,
      surface: surface,
      surfaceContainerHighest: surfaceElevated,
      outline: border,
      error: danger,
      onPrimary: Colors.white,
      onSecondary: Colors.white,
      onSurface: textMain,
    ),
    focusColor: secondary.withValues(alpha: 0.22),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        color: textMain,
        fontSize: 26,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        height: 1.18,
      ),
      headlineSmall: TextStyle(
        color: textMain,
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      titleLarge: TextStyle(
        color: textMain,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      titleMedium: TextStyle(
        color: textMain,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: TextStyle(
        color: textBody,
        fontSize: 14.5,
        height: 1.55,
      ),
      bodyMedium: TextStyle(
        color: textMuted,
        fontSize: 13.5,
        height: 1.45,
      ),
      labelMedium: TextStyle(
        color: textMain,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      labelSmall: TextStyle(
        color: textMuted,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: primary,
        foregroundColor: Colors.white,
        elevation: 0,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: textMain,
        backgroundColor: background,
        elevation: 0,
        minimumSize: const Size(0, 48),
        side: const BorderSide(color: border),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        textStyle: const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: primary,
        textStyle: const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      hintStyle: const TextStyle(color: textSubtle, fontSize: 14),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: primary, width: 1.5),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: peachTrack,
      selectedColor: primary,
      labelStyle: const TextStyle(
        color: textMain,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: const TextStyle(
        color: Colors.white,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      side: const BorderSide(color: Colors.transparent),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surfaceElevated,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: primarySoft,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11.5,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? primary : textMuted,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          color: selected ? primary : textMuted,
        );
      }),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: border),
      ),
      titleTextStyle: const TextStyle(
        color: textMain,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: const TextStyle(
        color: textMuted,
        fontSize: 14,
        height: 1.45,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: textMain,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
  );

  /// Preserved alias so existing call sites & widget tests continue seamlessly.
  static ThemeData get darkTheme => lightTheme;
}
