import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/motion/motion.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/main.dart';
import 'package:tel_iseng/shared/widgets/tel_iseng_bottom_nav.dart';

import '../test/support/fixtures.dart';

const _merapi = 'Gunung Merapi';

Finder _nav(String label) => find.descendant(
  of: find.byType(TelIsengBottomNav),
  matching: find.text(label),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => Motion.instance.reset());

  testWidgets('a resident walks through every main screen', (tester) async {
    AppData.instance = await seededAppData();
    Motion.instance.load(AppData.instance.store);
    await tester.pumpWidget(const TelIsengApp());
    await tester.pumpAndSettle(const Duration(seconds: 1));

    expect(find.text(_merapi), findsOneWidget);
    expect(find.text(AppStrings.osmAttribution), findsOneWidget);

    await tester.tap(_nav(AppStrings.navEvacuation));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.evacuationStartButton), findsOneWidget);

    await tester.tap(find.text(AppStrings.evacuationStartButton));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.activeNavTitle), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await tester.tap(_nav(AppStrings.navPosko));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.poskoCreate), findsOneWidget);

    await tester.tap(
      find.bySemanticsLabel(AppStrings.centerHistorySemanticLabel),
    );
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.historyTitle), findsOneWidget);

    await tester.tap(_nav(AppStrings.navSettings));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.settingsPageTitle), findsWidgets);
    expect(find.text('0274-555000'), findsOneWidget);
  });

  testWidgets('turning animations off makes navigation instant', (
    tester,
  ) async {
    AppData.instance = await seededAppData();
    Motion.instance.load(AppData.instance.store);
    await tester.pumpWidget(const TelIsengApp());
    await tester.pumpAndSettle(const Duration(seconds: 1));

    await tester.tap(_nav(AppStrings.navSettings));
    await tester.pumpAndSettle();
    final title = find.text(AppStrings.settingsAnimationsTitle);
    await tester.scrollUntilVisible(title, 200);
    await tester.tap(
      find.descendant(
        of: find.ancestor(of: title, matching: find.byType(Row)).first,
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    expect(Motion.instance.enabled, isFalse);

    if (find.byIcon(Icons.arrow_back).evaluate().isNotEmpty) {
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
    }
    await tester.tap(_nav(AppStrings.navEvacuation));
    await tester.pump();
    expect(find.text(AppStrings.evacuationStartButton), findsOneWidget);
  });
}
