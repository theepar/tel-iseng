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
    await tester.tap(find.text('Tampilkan Semua'));
    await tester.pumpAndSettle();

    expect(selections, [
      HazardLayerFilter.volcano,
      HazardLayerFilter.tsunami,
      HazardLayerFilter.all,
      HazardLayerFilter.earthquake,
      HazardLayerFilter.all,
    ]);
  });
}
