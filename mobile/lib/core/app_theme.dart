import 'package:flutter/material.dart';
    class AppTheme {
      //app color
      static const Color background = Color(0xFF0B0D17);
      static const Color surface = Color(0xFF151827);
      static const Color primary = Color(0xFF8B5CF6);
      static const Color secondary = Color(0xFF38BDF8);

      //text color
      static const Color textPrimary = Color(0xFF8B5CF6);
      static const Color textSecondary = Color(0xFF38BDF8);

      //theme data
    static ThemeData darkTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
    );
    }