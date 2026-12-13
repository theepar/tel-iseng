import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/location/location_service.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/evacuation/presentation/evacuation_screen.dart';

import '../../support/fixtures.dart';

void main() {
  Future<void> openScreen(WidgetTester tester, AppData data) async {
    AppData.instance = data;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 850);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: EvacuationScreen())),
    );
    await tester.pumpAndSettle();
  }

  Future<void> select(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).first);
    await tester.pumpAndSettle();
  }

  testWidgets('local route and shelter stay visible without an active hazard', (
    tester,
  ) async {
    await openScreen(tester, await seededAppData(withMagma: false));

    expect(find.text(AppStrings.evacuationShelterCardTitle), findsOneWidget);
    expect(find.textContaining('Barak A'), findsOneWidget);
    expect(find.byIcon(Icons.shield), findsOneWidget);
    expect(find.byType(PolylineLayer), findsNothing);

    await select(tester, AppStrings.evacuationPillRoute);
    expect(find.text(AppStrings.evacuationCardTitle), findsOneWidget);
    expect(find.text(AppStrings.evacuationStartButton), findsOneWidget);
    expect(find.byType(PolylineLayer), findsOneWidget);

    await select(tester, AppStrings.evacuationPillSafeDistance);
    expect(find.text(AppStrings.safeDistanceTitle), findsOneWidget);
    expect(find.text('Data bahaya belum tersedia'), findsOneWidget);
    expect(find.byType(PolylineLayer), findsNothing);
  });

  testWidgets('without GPS each tab shows its own status', (tester) async {
    await openScreen(tester, await seededAppData(location: LocationService()));

    expect(find.text(AppStrings.evacuationShelterCardTitle), findsOneWidget);
    expect(find.text(AppStrings.tripNeedLocation), findsOneWidget);

    await select(tester, AppStrings.evacuationPillRoute);
    expect(find.text(AppStrings.evacuationCardTitle), findsOneWidget);
    expect(find.text(AppStrings.tripNeedLocation), findsOneWidget);

    await select(tester, AppStrings.evacuationPillSafeDistance);
    expect(find.text(AppStrings.safeDistanceTitle), findsOneWidget);
    expect(find.textContaining('Radius bahaya: 7.0 km'), findsOneWidget);
    expect(find.text(AppStrings.tripNeedLocation), findsOneWidget);
  });
}
