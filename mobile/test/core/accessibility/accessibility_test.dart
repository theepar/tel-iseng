import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/accessibility/accessibility.dart';
import 'package:tel_iseng/features/hazard/models/hazard_style.dart';
import 'package:tel_iseng/features/hazard/models/hazard_summary.dart';
import 'package:tel_iseng/features/settings/presentation/accessibility_screen.dart';

void main() {
  testWidgets('accessibility choices scale text and swap hazard colours', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.reset);
    final a11y = Accessibility.instance;
    addTearDown(() async {
      await a11y.setTextSize(TextSize.normal);
      await a11y.setColorSafe(false);
    });
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: a11y,
        builder: (context, _) => MaterialApp(
          builder: (context, child) => a11y.apply(context, child!),
          home: const AccessibilityScreen(),
        ),
      ),
    );
    final normal = HazardKind.earthquake.color;

    await tester.tap(find.text('Sangat besar'));
    await tester.pumpAndSettle();
    final context = tester.element(find.text('Teks tebal'));
    expect(MediaQuery.textScalerOf(context).scale(10), closeTo(14, 0.01));
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(find.text('Warna ramah buta warna'), 200);
    await tester.tap(find.text('Warna ramah buta warna'));
    await tester.pumpAndSettle();
    expect(HazardKind.earthquake.color, isNot(normal));
    expect(tester.takeException(), isNull);
  });
}
