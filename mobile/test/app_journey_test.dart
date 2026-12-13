import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/shared/widgets/tel_iseng_bottom_nav.dart';
import 'package:tel_iseng/main.dart';

import 'support/fixtures.dart';

const _merapi = 'Gunung Merapi';

void main() {
  testWidgets('Evakuasi shows a distant event as national information', (
    tester,
  ) async {
    AppData.instance = await seededAppData(
      location: FixedLocation(const LatLng(-6.9175, 107.6191)),
    );
    await tester.pumpWidget(const TelIsengApp());
    await tester.tap(find.text(AppStrings.navEvacuation));
    await tester.pumpAndSettle();

    expect(find.text('Pembaruan nasional'), findsOneWidget);
    expect(find.text(_merapi), findsOneWidget);
    expect(find.textContaining('Belum ada data posko'), findsOneWidget);
    expect(find.text(AppStrings.evacuationStartButton), findsNothing);
    await tester.tap(find.text(AppStrings.evacuationPillRoute));
    await tester.pumpAndSettle();
    expect(find.text('Rute dari lokasi Anda belum tersedia.'), findsOneWidget);
    expect(find.byType(PolylineLayer), findsNothing);
    await tester.tap(find.text(AppStrings.evacuationPillSafeDistance));
    await tester.pumpAndSettle();

    expect(find.text('Pembaruan nasional'), findsOneWidget);
    expect(find.text(_merapi), findsOneWidget);
    expect(find.text(AppStrings.routeButton), findsOneWidget);
    expect(find.text(AppStrings.evacuationStartButton), findsNothing);
  });

  testWidgets('Beranda renders OSM attribution, Merapi card, and bottom nav', (
    WidgetTester tester,
  ) async {
    AppData.instance = await seededAppData();
    await tester.pumpWidget(const TelIsengApp());

    expect(find.text(AppStrings.osmAttribution), findsOneWidget);
    expect(
      find.bySemanticsLabel(AppStrings.deviceLocationLabel),
      findsOneWidget,
    );

    expect(find.text(AppStrings.metricTimeLabel), findsOneWidget);
    expect(find.text(AppStrings.metricScaleLabel), findsOneWidget);
    expect(find.text(AppStrings.metricDistanceLabel), findsOneWidget);
    expect(find.text(_merapi), findsOneWidget);

    expect(find.text(AppStrings.magmaAttribution), findsNothing);
    expect(find.textContaining(AppStrings.freshnessPrefix), findsOneWidget);

    final circles = find.byType(CircleLayer);
    expect(circles, findsOneWidget);
    final marker = tester.widget<CircleLayer>(circles).circles.single;
    expect(marker.radius, 7000);
    expect(marker.useRadiusInMeter, isTrue);

    await tester.fling(find.text(_merapi), const Offset(0, -160), 800);
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.magmaAttribution), findsOneWidget);

    await tester.fling(find.text(_merapi), const Offset(0, -160), 800);
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.magmaAttribution), findsOneWidget);
    expect(find.text('Saya juga merasakannya'), findsNothing);

    await tester.fling(find.text(_merapi), const Offset(0, 200), 800);
    await tester.pumpAndSettle();
    expect(find.text(_merapi), findsOneWidget);

    await tester.fling(find.text(_merapi), const Offset(0, 200), 800);
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.metricTimeLabel), findsOneWidget);
    expect(find.text(_merapi), findsOneWidget);
    expect(find.text(AppStrings.magmaAttribution), findsNothing);

    await tester.tap(find.text(_merapi));
    await tester.pumpAndSettle();
    expect(find.text(_merapi), findsOneWidget);
    expect(find.text(AppStrings.metricTimeLabel), findsOneWidget);
    expect(find.text(AppStrings.magmaAttribution), findsOneWidget);

    await tester.fling(find.text(_merapi), const Offset(0, 200), 800);
    await tester.pumpAndSettle();

    expect(find.text(AppStrings.navHome), findsOneWidget);
    expect(find.text(AppStrings.navEvacuation), findsOneWidget);
    expect(find.text(AppStrings.navPosko), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(AppStrings.layersLabel));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.mapLayerTitle), findsOneWidget);
    expect(find.text('Semua Bencana'), findsNothing);
    expect(find.text(AppStrings.layerEarthquake), findsOneWidget);
    expect(find.text(AppStrings.layerVolcano), findsOneWidget);
    expect(find.text(AppStrings.layerLandslide), findsOneWidget);
    expect(find.text(AppStrings.layerTsunami), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text(AppStrings.navEvacuation));
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(AppStrings.deviceLocationLabel),
      findsOneWidget,
    );
    expect(find.text(AppStrings.evacuationShelterCardTitle), findsOneWidget);
    expect(find.text(AppStrings.evacuationStartButton), findsOneWidget);
    expect(find.text('Kapasitas 800 slot'), findsOneWidget);
    expect(find.text(AppStrings.evacuationPillSafeDistance), findsOneWidget);
    expect(find.text(AppStrings.evacuationPillShelter), findsWidgets);

    await tester.tap(find.text(AppStrings.evacuationPillSafeDistance));
    await tester.pump();
    expect(find.text(AppStrings.safeDistanceTitle), findsOneWidget);
    expect(find.textContaining(' · Gunung api'), findsNothing);
    expect(find.byIcon(Icons.verified_user), findsNothing);
    expect(find.text(AppStrings.safeDistanceAutoGps), findsOneWidget);
    expect(find.text(AppStrings.tripNeedLocation), findsNothing);

    await tester.tap(find.text(AppStrings.evacuationPillRoute));
    await tester.pump();
    expect(find.text(AppStrings.evacuationCardTitle), findsOneWidget);
    expect(find.text('93 mnt'), findsOneWidget);
    expect(find.text('6.9 km'), findsOneWidget);
    expect(find.text('800 slot'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 90));
    expect(
      find.text(AppStrings.evacuationStartButton).hitTestable(),
      findsOneWidget,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(AppStrings.evacuationStartButton));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.activeNavTitle), findsOneWidget);
    expect(find.textContaining('Barak A'), findsWidgets);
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

    await tester.tap(find.byTooltip(AppStrings.tripEnd));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.tripEndTitle), findsOneWidget);
    await tester.tap(find.text(AppStrings.cancel));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.activeNavTitle), findsOneWidget);
    await tester.tap(find.byTooltip(AppStrings.tripEnd));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, AppStrings.tripEnd));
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
        of: find.byType(TelIsengBottomNav),
        matching: find.text(AppStrings.navSettings),
      ),
      findsOneWidget,
    );
    expect(find.text(AppStrings.historyFilterNearestKm(15)), findsOneWidget);
    expect(find.text(AppStrings.historyFilterTsunami), findsOneWidget);
    expect(find.text('Gempa M 4.2'), findsOneWidget);

    await tester.tap(find.text(AppStrings.historyFilterNearestKm(15)));
    await tester.pump();
    expect(find.text(_merapi), findsOneWidget);
    expect(find.text('Gempa M 4.2'), findsNothing);

    await tester.tap(find.text(_merapi));
    await tester.pumpAndSettle();
    expect(find.text('Level III'), findsWidgets);

    await tester.tapAt(const Offset(90, 145));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.metricTimeLabel), findsNothing);
    await tester.tap(find.bySemanticsLabel('Pinpoint $_merapi'));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.metricTimeLabel), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(TelIsengBottomNav),
        matching: find.text(AppStrings.navSettings),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.settingsPageTitle), findsWidgets);
    expect(find.byType(TelIsengBottomNav), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byIcon(Icons.arrow_back),
      ),
      findsNothing,
    );
    expect(find.text(AppStrings.settingsTabAlarm), findsOneWidget);
    expect(find.text(AppStrings.settingsTabChecklist), findsOneWidget);
    expect(find.text(AppStrings.settingsTestAlarm), findsOneWidget);
    expect(find.text(AppStrings.settingsNearestRadiusTitle), findsOneWidget);

    await tester.ensureVisible(
      find.text(AppStrings.settingsNearestRadiusTitle),
    );
    await tester.tap(find.text(AppStrings.settingsNearestRadiusTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('25 km'));
    await tester.pump();
    await tester.tap(find.text(AppStrings.close));
    await tester.pumpAndSettle();
    expect(
      find.text(AppStrings.settingsNearestRadiusSubtitle(25)),
      findsOneWidget,
    );
    expect(find.text('Peta Offline'), findsNothing);
    expect(
      find.text(AppStrings.settingsEmergencyContactsTitle),
      findsOneWidget,
    );
    expect(find.text('0274-555000'), findsOneWidget);
    expect(find.text('115'), findsOneWidget);

    await tester.ensureVisible(find.text(AppStrings.settingsTestAlarm));
    await tester.tap(find.text(AppStrings.settingsTestAlarm));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.settingsConfirmCancel), findsOneWidget);
    await tester.tap(find.text(AppStrings.settingsConfirmCancel));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text(AppStrings.settingsTabChecklist));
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
