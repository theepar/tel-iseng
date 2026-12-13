import 'package:flutter/material.dart';

import '../../../core/accessibility/accessibility.dart';
import '../../../core/theme/app_theme.dart';
import 'hazard_summary.dart';

extension HazardKindStyle on HazardKind {
  String get label => switch (this) {
    HazardKind.volcano => 'Gunung api',
    HazardKind.earthquake => 'Gempa bumi',
    HazardKind.landslide => 'Tanah longsor',
    HazardKind.tsunami => 'Tsunami',
  };

  IconData get icon => switch (this) {
    HazardKind.volcano => Icons.volcano,
    HazardKind.earthquake => Icons.crisis_alert,
    HazardKind.landslide => Icons.landslide,
    HazardKind.tsunami => Icons.tsunami,
  };

  Color get color => Accessibility.instance.colorSafe
      ? switch (this) {
          HazardKind.volcano => const Color(0xFFD55E00),
          HazardKind.earthquake => const Color(0xFFCC79A7),
          HazardKind.landslide => const Color(0xFF000000),
          HazardKind.tsunami => const Color(0xFF0072B2),
        }
      : switch (this) {
          HazardKind.volcano => AppColors.iconRed,
          HazardKind.earthquake => const Color(0xFF7C3AED),
          HazardKind.landslide => const Color(0xFFB45309),
          HazardKind.tsunami => const Color(0xFF0284C7),
        };
}
