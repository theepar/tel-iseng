import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/motion/motion.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/core/theme/app_theme.dart';
import 'package:tel_iseng/features/evacuation/presentation/evacuation_navigation_screen.dart';
import 'package:tel_iseng/features/evacuation/presentation/evacuation_screen.dart';
import 'package:tel_iseng/features/hazard/presentation/magma_info_screen.dart';
import 'package:tel_iseng/features/history/presentation/disaster_history_screen.dart';
import 'package:tel_iseng/features/home/presentation/home_screen.dart';
import 'package:tel_iseng/features/posko/presentation/posko_editor_screen.dart';
import 'package:tel_iseng/features/posko/presentation/posko_forum_screen.dart';
import 'package:tel_iseng/features/posko/presentation/posko_screen.dart';
import 'package:tel_iseng/features/settings/presentation/accessibility_screen.dart';
import 'package:tel_iseng/features/settings/presentation/settings_screen.dart';
import 'package:tel_iseng/features/settings/presentation/usage_guide_screen.dart';
import 'package:tel_iseng/features/sos/presentation/sos_sheet.dart';
import 'package:tel_iseng/main.dart';

import '../support/fixtures.dart';

final _pages = <String, Widget Function()>{
  'home': () => const HomeScreen(),
  'evacuation': () => const EvacuationScreen(),
  'navigation': () => const EvacuationNavigationScreen(),
  'posko': () => const PoskoScreen(),
  'posko editor': () => const PoskoEditorScreen(),
  'forum': () => const PoskoForumScreen(forumId: 'f1', title: 'Posko'),
  'history': () => const DisasterHistoryScreen(),
  'geology info': () => const MagmaInfoScreen(),
  'settings': () => const SettingsScreen(),
  'accessibility': () => const AccessibilityScreen(),
  'usage guide': () => const UsageGuideScreen(),
  'sos': () => const Scaffold(body: SosSheet()),
};

void main() {
  tearDown(() => Motion.instance.reset());

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  for (final MapEntry(key: name, value: build) in _pages.entries) {
    testWidgets('$name moves only while animations are on', (tester) async {
      AppData.instance = await seededAppData();

      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: build()),
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await close(tester);

      await Motion.instance.setEnabled(false);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: build()),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      await close(tester);
    });
  }

  testWidgets('tabs, sheets and switches are still with animations off', (
    tester,
  ) async {
    AppData.instance = await seededAppData();
    await Motion.instance.setEnabled(false);
    await tester.pumpWidget(const TelIsengApp());

    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 210));
      expect(tester.binding.transientCallbackCount, 0);
    }

    for (final label in [
      AppStrings.navEvacuation,
      AppStrings.navPosko,
      AppStrings.navSettings,
      AppStrings.navHome,
    ]) {
      await tester.tap(find.text(label).last);
      await settle();
    }

    await tester.tap(find.text(AppStrings.navSettings).last);
    await settle();
    final tile = find.text('Izin Lokasi Presisi');
    await tester.ensureVisible(tile);
    await settle();
    await tester.tap(tile);
    await settle();
    await tester.tap(find.byType(Switch).last);
    await settle();
    await close(tester);
  });
}
