import 'package:flutter/material.dart';

abstract final class AppColors {
  static const Color primaryBlue = Color(0xFF0084FF);
  static const Color surfaceWhite = Color(0xFFFFFFFF);
  static const Color textPrimary = Color(0xFF111827);
  static const Color textSecondary = Color(0xFF4B5563);
  static const Color textMuted = Color(0xFF6B7280);
  static const Color navInactive = Color(0xFF8E95A2);
  static const Color divider = Color(0xFFE5E7EB);
  static const Color dragHandle = Color(0xFFD1D5DB);

  // Status / icon accents from design
  static const Color iconBlue = Color(0xFF0040FF);
  static const Color iconRed = Color(0xFFE11D1D);
  static const Color iconAmber = Color(0xFFFACC15);
  static const Color shadow = Color(0x1F000000);
}

abstract final class AppTheme {
  static ThemeData get light {
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.primaryBlue,
        surface: AppColors.surfaceWhite,
      ),
      scaffoldBackgroundColor: AppColors.surfaceWhite,
      fontFamily: 'Roboto',
    );
  }
}
