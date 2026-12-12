import 'package:flutter/material.dart';

import '../motion/motion.dart';

abstract final class AppColors {
  static const Color primaryBlue = Color(0xFF0084FF);
  static const Color surfaceWhite = Color(0xFFFFFFFF);
  static const Color textPrimary = Color(0xFF111827);
  static const Color textSecondary = Color(0xFF4B5563);
  static const Color textMuted = Color(0xFF6B7280);
  static const Color navInactive = Color(0xFF8E95A2);
  static const Color divider = Color(0xFFE5E7EB);
  static const Color dragHandle = Color(0xFFD1D5DB);

  static const Color iconBlue = primaryBlue;
  static const Color iconRed = Color(0xFFE11D1D);
  static const Color iconAmber = Color(0xFFFACC15);
  static const Color shadow = Color(0x1F000000);
}

abstract final class AppTheme {
  static ThemeData get light {
    final buttonStyle = ButtonStyle(
      animationDuration: Motion.d(const Duration(milliseconds: 160)),
      foregroundBuilder: Motion.buttonContent,
    );
    return ThemeData(
      useMaterial3: true,
      splashFactory: Motion.instance.enabled ? null : NoSplash.splashFactory,
      highlightColor: Motion.instance.enabled ? null : Colors.transparent,
      filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
      outlinedButtonTheme: OutlinedButtonThemeData(style: buttonStyle),
      textButtonTheme: TextButtonThemeData(style: buttonStyle),
      iconButtonTheme: IconButtonThemeData(style: buttonStyle),
      chipTheme: ChipThemeData(
        selectedColor: AppColors.primaryBlue,
        checkmarkColor: AppColors.surfaceWhite,
        labelStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AppColors.surfaceWhite
                : AppColors.textPrimary,
          ),
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: MotionPageTransitionsBuilder(),
          TargetPlatform.iOS: MotionPageTransitionsBuilder(),
          TargetPlatform.fuchsia: MotionPageTransitionsBuilder(),
          TargetPlatform.linux: MotionPageTransitionsBuilder(),
          TargetPlatform.macOS: MotionPageTransitionsBuilder(),
          TargetPlatform.windows: MotionPageTransitionsBuilder(),
        },
      ),
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.primaryBlue,
        surface: AppColors.surfaceWhite,
      ).copyWith(primary: AppColors.primaryBlue),
      scaffoldBackgroundColor: AppColors.surfaceWhite,
      fontFamily: 'Inter',
    );
  }
}
