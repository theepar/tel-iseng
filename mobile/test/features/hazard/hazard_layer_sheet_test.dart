import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

  testWidgets('layer sheet has no show-all chip and offers time periods', (
    tester,
  ) async {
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

    expect(find.text('Tampilkan Semua'), findsNothing);
    await tester.tap(find.text(AppStrings.periodWeek));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.periodWeek));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.periodToday));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.periodMonth));
    await tester.pumpAndSettle();

    expect(periods, [
      HazardPeriod.week,
      HazardPeriod.all,
      HazardPeriod.today,
      HazardPeriod.month,
    ]);
  });

  test('periods follow the calendar day, week and month', () {
    final now = DateTime(2026, 12, 16, 10, 30);
    const unknown = 1 << 20;

    expect(minutesInPeriod(unknown, HazardPeriod.all, now), isTrue);
    expect(minutesInPeriod(unknown, HazardPeriod.today, now), isFalse);

    expect(minutesInPeriod(30, HazardPeriod.today, now), isTrue);
    expect(minutesInPeriod(630, HazardPeriod.today, now), isTrue);
    expect(minutesInPeriod(631, HazardPeriod.today, now), isFalse);

    final sinceMonday = now.difference(DateTime(2026, 12, 14)).inMinutes;
    expect(minutesInPeriod(sinceMonday, HazardPeriod.week, now), isTrue);
    expect(minutesInPeriod(sinceMonday + 1, HazardPeriod.week, now), isFalse);

    final sinceFirst = now.difference(DateTime(2026, 12)).inMinutes;
    expect(minutesInPeriod(sinceFirst, HazardPeriod.month, now), isTrue);
    expect(minutesInPeriod(sinceFirst + 1, HazardPeriod.month, now), isFalse);
  });
}
