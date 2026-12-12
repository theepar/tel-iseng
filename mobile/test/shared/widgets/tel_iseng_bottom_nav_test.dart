import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/evacuation/data/evac_tracker.dart';
import 'package:tel_iseng/features/evacuation/presentation/evac_trip_card.dart';
import 'package:tel_iseng/shared/widgets/tel_iseng_bottom_nav.dart';

void main() {
  testWidgets('bottom nav has five buttons and routes each tap', (
    tester,
  ) async {
    final tabs = <int>[];
    var center = 0;
    var settings = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: TelIsengBottomNav(
            currentIndex: 0,
            onTabSelected: tabs.add,
            onCenterPressed: () => center++,
            onSettingsPressed: () => settings++,
          ),
        ),
      ),
    );

    expect(find.text(AppStrings.navHome), findsOneWidget);
    expect(find.text(AppStrings.navEvacuation), findsOneWidget);
    expect(find.text(AppStrings.navPosko), findsOneWidget);
    expect(find.text(AppStrings.navSettings), findsOneWidget);
    expect(
      find.bySemanticsLabel(AppStrings.centerHistorySemanticLabel),
      findsOneWidget,
    );

    await tester.tap(find.text(AppStrings.navHome));
    await tester.tap(find.text(AppStrings.navEvacuation));
    await tester.tap(find.text(AppStrings.navPosko));
    await tester.tap(find.text(AppStrings.navSettings));
    await tester.tap(
      find.bySemanticsLabel(AppStrings.centerHistorySemanticLabel),
    );
    expect(tabs, [0, 1, 2]);
    expect(settings, 1);
    expect(center, 1);
  });

  test('trip labels round distance like the notification', () {
    expect(evacDistanceLabel(-5), '0 m');
    expect(evacDistanceLabel(237), '240 m');
    expect(evacDistanceLabel(62), '60 m');
    expect(evacDistanceLabel(99), '100 m');
    expect(evacDistanceLabel(1240), '1.2 km');
  });

  test('trip eta label covers seconds, minutes and hours', () {
    expect(evacEtaLabel(30), AppStrings.tripEtaUnderMinute);
    expect(evacEtaLabel(61), '2 ${AppStrings.tripUnitMinute}');
    expect(
      evacEtaLabel(3780),
      '1 ${AppStrings.tripUnitHour} 3 ${AppStrings.tripUnitMinute}',
    );
  });

  test('every stage has a label', () {
    for (final s in EvacStage.values) {
      expect(evacStageLabel(s), isNotEmpty);
    }
  });
}
