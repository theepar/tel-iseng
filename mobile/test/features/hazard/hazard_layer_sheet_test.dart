import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/features/hazard/data/magma_map.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/hazard/presentation/hazard_layer_sheet.dart';

void main() {
  testWidgets('layer sheet allows one filter and tapping it again clears it', (
    tester,
  ) async {
    final selections = <HazardLayerFilter>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showHazardLayerSheet(
                  context: context,
                  selectedLayer: HazardLayerFilter.all,
                  onLayerSelected: selections.add,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Semua Bencana'), findsNothing);

    await tester.tap(find.text(AppStrings.layerVolcano));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.layerTsunami));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.layerTsunami));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.layerEarthquake));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.layerEarthquake));
    await tester.pumpAndSettle();

    expect(selections, [
      HazardLayerFilter.volcano,
      HazardLayerFilter.tsunami,
      HazardLayerFilter.all,
      HazardLayerFilter.earthquake,
      HazardLayerFilter.all,
    ]);
  });

  testWidgets(
    'layer sheet shows Tampilkan Semua chip and offers time periods',
    (tester) async {
      final periods = <HazardPeriod>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showHazardLayerSheet(
                    context: context,
                    selectedLayer: HazardLayerFilter.all,
                    onLayerSelected: (_) {},
                    onPeriodSelected: periods.add,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Tampilkan Semua'), findsOneWidget);
      await tester.tap(find.text(AppStrings.periodWeek));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.periodWeek));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.periodToday));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.periodMonth));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppStrings.periodAll));
      await tester.pumpAndSettle();

      expect(periods, [
        HazardPeriod.week,
        HazardPeriod.all,
        HazardPeriod.today,
        HazardPeriod.month,
        HazardPeriod.all,
      ]);
    },
  );

  test('periods follow the last 24 hours, the week and the month', () {
    final now = DateTime(2026, 12, 16, 10, 30);
    const unknown = 1 << 20;

    expect(minutesInPeriod(unknown, HazardPeriod.all, now), isTrue);
    expect(minutesInPeriod(unknown, HazardPeriod.today, now), isFalse);

    expect(minutesInPeriod(30, HazardPeriod.today, now), isTrue);
    expect(minutesInPeriod(1439, HazardPeriod.today, now), isTrue);
    expect(minutesInPeriod(1440, HazardPeriod.today, now), isFalse);

    final sinceMonday = now.difference(DateTime(2026, 12, 14)).inMinutes;
    expect(minutesInPeriod(sinceMonday, HazardPeriod.week, now), isTrue);
    expect(minutesInPeriod(sinceMonday + 1, HazardPeriod.week, now), isFalse);

    final sinceFirst = now.difference(DateTime(2026, 12)).inMinutes;
    expect(minutesInPeriod(sinceFirst, HazardPeriod.month, now), isTrue);
    expect(minutesInPeriod(sinceFirst + 1, HazardPeriod.month, now), isFalse);
  });

  test('volcano status is never hidden by a time period', () {
    final now = DateTime.utc(2026, 12, 13, 12);
    MagmaPoint point(MagmaPointKind kind) => MagmaPoint(
      kind,
      const LatLng(-7.5, 110.4),
      'p',
      datetime: '2020-11-05',
    );

    expect(
      magmaPointInPeriod(
        point(MagmaPointKind.volcano),
        HazardPeriod.today,
        now: now,
      ),
      isTrue,
    );
    expect(
      magmaPointInPeriod(
        point(MagmaPointKind.earthquake),
        HazardPeriod.today,
        now: now,
      ),
      isFalse,
    );
  });
}
