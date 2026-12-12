import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/motion/motion.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/hazard/presentation/hazard_info_card.dart';
import 'package:tel_iseng/shared/widgets/map_card.dart';

import '../../support/fixtures.dart';

void main() {
  tearDown(() => Motion.instance.reset());

  for (final width in [375.0, 768.0, 1440.0]) {
    testWidgets('map card expands, collapses and exits at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 812);
      addTearDown(tester.view.reset);
      final hazard = (await seededAppData()).latestHazard!;
      final visible = ValueNotifier(false);
      addTearDown(visible.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: ValueListenableBuilder(
                  valueListenable: visible,
                  builder: (context, show, _) => MapCardTransition(
                    child: show
                        ? HazardInfoCard(
                            summary: hazard,
                            startMinimized: true,
                            onSwipeDown: () => visible.value = false,
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final title = find.text(hazard.name);
      final details = find.text(AppStrings.magmaAttribution);
      visible.value = true;
      await tester.pump();
      final start = tester.getCenter(title).dy;
      await tester.pump(const Duration(milliseconds: 80));
      final entering = tester.getCenter(title).dy;
      await tester.pumpAndSettle();
      final settled = tester.getCenter(title).dy;
      expect(entering, inExclusiveRange(settled, start));

      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(details, findsOneWidget);
      final expanded = tester.getCenter(title).dy;
      await tester.fling(title, const Offset(0, 90), 600);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      expect(details, findsOneWidget);
      expect(tester.getCenter(title).dy, inExclusiveRange(expanded, settled));
      await tester.pumpAndSettle();
      expect(details, findsNothing);

      final drag = await tester.startGesture(tester.getCenter(title));
      await drag.moveBy(const Offset(0, 24));
      await drag.moveBy(const Offset(0, 62));
      await tester.pump();
      final dragged = tester.getCenter(title).dy;
      expect(dragged, greaterThan(settled));
      await drag.up();
      await tester.pump();
      expect(visible.value, isFalse);
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getCenter(title).dy, greaterThanOrEqualTo(dragged));
      expect(title.hitTestable(), findsNothing);
      await tester.pumpAndSettle();
      expect(title, findsNothing);
    });
  }

  testWidgets('a quick replacement blocks the outgoing card and settles', (
    tester,
  ) async {
    Future<void> show(String? name) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MapCardTransition(
            child: name == null
                ? null
                : TextButton(
                    key: ValueKey(name),
                    onPressed: () {},
                    child: Text(name),
                  ),
          ),
        ),
      ),
    );
    await show('First');
    await tester.pumpAndSettle();
    await show('Second');
    await tester.pump(const Duration(milliseconds: 70));
    expect(find.text('First'), findsOneWidget);
    expect(find.text('First').hitTestable(), findsNothing);
    expect(find.text('Second').hitTestable(), findsOneWidget);
    await show(null);
    await show('First');
    await tester.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsNothing);

    await Motion.instance.setEnabled(false);
    await show('Second');
    expect(find.text('First'), findsNothing);
    expect(find.text('Second').hitTestable(), findsOneWidget);
    await show(null);
    expect(find.text('Second'), findsNothing);
  });
}
