import 'package:flutter_test/flutter_test.dart';

import 'package:tel_iseng/l10n/app_strings.dart';
import 'package:tel_iseng/main.dart';

void main() {
  testWidgets('Beranda renders OSM attribution, Merapi card, and bottom nav',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TelIsengApp());

    expect(find.text(AppStrings.merapiName), findsOneWidget);
    expect(find.text(AppStrings.merapiLocation), findsOneWidget);
    expect(find.text(AppStrings.osmAttribution), findsOneWidget);
    expect(find.text(AppStrings.metricTimeLabel), findsOneWidget);
    expect(find.text(AppStrings.metricScaleLabel), findsOneWidget);
    expect(find.text(AppStrings.metricDistanceLabel), findsOneWidget);

    expect(find.text(AppStrings.navHome), findsOneWidget);
    expect(find.text(AppStrings.navEvacuation), findsOneWidget);
    expect(find.text(AppStrings.navFamily), findsOneWidget);
    expect(find.text(AppStrings.navVolunteer), findsOneWidget);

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
    expect(find.text(AppStrings.evacuationCardTitle), findsOneWidget);
    expect(find.text(AppStrings.evacuationStartButton), findsOneWidget);
    expect(find.text(AppStrings.evacuationMetricTimeValue), findsOneWidget);
    expect(find.text(AppStrings.evacuationMetricDistanceValue), findsOneWidget);
    expect(find.text(AppStrings.evacuationMetricCapacityValue), findsOneWidget);
    expect(find.text(AppStrings.evacuationPillSafeDistance), findsOneWidget);
    expect(find.text(AppStrings.evacuationPillShelter), findsOneWidget);
  });
}
