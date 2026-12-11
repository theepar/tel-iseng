import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tel_iseng/l10n/app_strings.dart';
import 'package:tel_iseng/widgets/tel_iseng_bottom_nav.dart';
import 'package:tel_iseng/main.dart';
import 'package:tel_iseng/screens/disaster_history_screen.dart';

void main() {
  testWidgets('Beranda renders OSM attribution, Merapi card, and bottom nav', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const TelIsengApp());

    expect(find.text(AppStrings.osmAttribution), findsOneWidget);

    // Initially shows the latest hazard card (Gunung Merapi)
    expect(find.text(AppStrings.metricTimeLabel), findsOneWidget);
    expect(find.text(AppStrings.metricScaleLabel), findsOneWidget);
    expect(find.text(AppStrings.metricDistanceLabel), findsOneWidget);
    expect(find.text(AppStrings.merapiName), findsOneWidget);
    expect(find.text(AppStrings.merapiLocation), findsOneWidget);
    expect(find.text(AppStrings.feltButtonLabel), findsNothing);

    // Swipe up on the card to reveal "Saya juga merasakannya"
    await tester.fling(
      find.text(AppStrings.merapiName),
      const Offset(0, -160),
      800,
    );
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.feltButtonLabel), findsOneWidget);

    // Swipe down once to collapse, swipe down again to dismiss
    await tester.fling(
      find.text(AppStrings.merapiName),
      const Offset(0, 200),
      800,
    );
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.feltButtonLabel), findsNothing);
    expect(find.text(AppStrings.merapiName), findsOneWidget);

    await tester.fling(
      find.text(AppStrings.merapiName),
      const Offset(0, 200),
      800,
    );
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.merapiName), findsNothing);
    expect(find.text(AppStrings.metricTimeLabel), findsNothing);

    // Tap Merapi pinpoint to reveal the HazardInfoCard again
    await tester.tap(
      find.bySemanticsLabel('Pinpoint ${AppStrings.merapiName}'),
    );
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.merapiName), findsOneWidget);

    expect(find.text(AppStrings.navHome), findsOneWidget);
    expect(find.text(AppStrings.navEvacuation), findsOneWidget);
    expect(find.text(AppStrings.navPosko), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(AppStrings.layersLabel));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.mapLayerTitle), findsOneWidget);
    expect(find.text(AppStrings.layerAll), findsOneWidget);
    expect(find.text(AppStrings.layerEarthquake), findsOneWidget);
    expect(find.text(AppStrings.layerVolcano), findsOneWidget);
    expect(find.text(AppStrings.layerLandslide), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text(AppStrings.navEvacuation));
    await tester.pump();
    expect(find.text(AppStrings.evacuationShelterCardTitle), findsOneWidget);
    expect(find.text(AppStrings.evacuationStartButton), findsOneWidget);
    expect(find.text(AppStrings.evacuationMetricTimeValue), findsOneWidget);
    expect(find.text(AppStrings.evacuationMetricDistanceValue), findsOneWidget);
    expect(find.text(AppStrings.evacuationMetricCapacityValue), findsOneWidget);
    expect(find.text(AppStrings.evacuationPillSafeDistance), findsOneWidget);
    expect(find.text(AppStrings.evacuationPillShelter), findsWidgets);

    await tester.tap(find.text(AppStrings.evacuationPillSafeDistance));
    await tester.pump();
    expect(
      find.textContaining(AppStrings.safeDistanceTitle),
      findsOneWidget,
    );
    expect(find.text(AppStrings.safeDistanceAutoGps), findsOneWidget);

    await tester.tap(find.text(AppStrings.evacuationPillRoute));
    await tester.pump();
    expect(find.text(AppStrings.evacuationCardTitle), findsOneWidget);

    await tester.tap(find.text(AppStrings.evacuationStartButton));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.activeNavTitle), findsOneWidget);
    expect(find.text(AppStrings.activeNavDestName), findsOneWidget);
    expect(find.text(AppStrings.activeNavSimulateNext), findsOneWidget);
    expect(find.text(AppStrings.activeNavMarkSafe), findsOneWidget);
    expect(find.text(AppStrings.activeNavAllStepsTitle), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(AppStrings.activeNavExpandMap));
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(AppStrings.activeNavCollapseMap),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel(AppStrings.activeNavCollapseMap));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(TelIsengBottomNav),
        matching: find.text(AppStrings.navPosko),
      ),
    );
    await tester.pump();
    expect(find.text(AppStrings.poskoTitle), findsWidgets);
    expect(find.text(AppStrings.poskoCreate), findsOneWidget);
    expect(find.text(AppStrings.poskoIntro), findsOneWidget);
    expect(find.text(AppStrings.poskoEmpty), findsOneWidget);

    await tester.tap(
      find.bySemanticsLabel(AppStrings.centerHistorySemanticLabel),
    );
    await tester.pump();
    expect(find.text(AppStrings.historyTitle), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(DisasterHistoryScreen),
        matching: find.text(AppStrings.historySettingsButton),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(TelIsengBottomNav),
        matching: find.text(AppStrings.navSettings),
      ),
      findsOneWidget,
    );
    expect(find.text(AppStrings.historyFilterNearest), findsOneWidget);
    expect(
      find.text('Peringatan Guguran Lava Pijar Gunung Merapi'),
      findsOneWidget,
    );

    await tester.tap(find.text(AppStrings.historyFilterNearest));
    await tester.pump();
    expect(find.text('Peringatan Banjir Lahar Hujan'), findsOneWidget);
    expect(find.text('Longsoran Tebing Jalan Lintas'), findsNothing);

    await tester.tap(find.text('Peringatan Banjir Lahar Hujan'));
    await tester.pumpAndSettle();
    expect(find.text('4.8 km'), findsOneWidget);
    expect(find.text('Waspada'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(DisasterHistoryScreen),
        matching: find.text(AppStrings.historySettingsButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.settingsPageTitle), findsWidgets);
    expect(find.text(AppStrings.settingsTabAlarm), findsOneWidget);
    expect(find.text(AppStrings.settingsTabChecklist), findsOneWidget);
    expect(find.text(AppStrings.settingsTestAlarm), findsOneWidget);
    expect(find.text('Peta Offline'), findsNothing);
    expect(
      find.text(AppStrings.settingsEmergencyContactsTitle),
      findsOneWidget,
    );
    expect(find.text('BPBD Kabupaten'), findsOneWidget);

    await tester.tap(find.text(AppStrings.settingsTestAlarm));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.settingsConfirmCancel), findsOneWidget);
    await tester.tap(find.text(AppStrings.settingsConfirmCancel));
    await tester.pumpAndSettle();

    await tester.tap(find.text(AppStrings.settingsTabChecklist));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Selimut darurat');
    await tester.tap(
      find.bySemanticsLabel(AppStrings.settingsChecklistAddLabel),
    );
    await tester.pumpAndSettle();
    expect(find.text('Selimut darurat'), findsOneWidget);
    expect(find.text('2/7 siap'), findsOneWidget);
  });
}
