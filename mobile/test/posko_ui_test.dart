import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/l10n/app_strings.dart';
import 'package:tel_iseng/screens/posko_editor_screen.dart';
import 'package:tel_iseng/screens/posko_forum_screen.dart';
import 'package:tel_iseng/widgets/route_advice_sheet.dart';

void main() {
  testWidgets('forum screen explains it needs internet in demo mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PoskoForumScreen(
          forumId: 'x:1',
          title: 'Posko Uji',
          subtitle: 'Jl. Uji',
          needs: 'air, selimut',
        ),
      ),
    );
    expect(find.text('Posko Uji'), findsOneWidget);
    expect(find.text(AppStrings.forumPublicNote), findsOneWidget);
    expect(find.text(AppStrings.forumOfflineNote), findsOneWidget);
    expect(find.text('selimut'), findsOneWidget);
  });

  testWidgets('forum screen shows closed banner', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PoskoForumScreen(forumId: 'x:1', title: 'Posko Uji', closed: true),
      ),
    );
    expect(find.text(AppStrings.forumClosedBanner), findsOneWidget);
    expect(find.text(AppStrings.forumHint), findsNothing);
  });

  testWidgets('editor requires a name before submitting', (tester) async {
    tester.view.physicalSize = const Size(800, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: PoskoEditorScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.editorSubmit));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.editorNameRequired), findsOneWidget);
  });

  testWidgets('route sheet shows profile controls and demo notice', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRouteAdviceSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.routeSheetTitle), findsOneWidget);
    expect(find.text(AppStrings.routeProfileTitle), findsOneWidget);
    expect(find.text(AppStrings.needWater), findsOneWidget);
    expect(find.text(AppStrings.routeModeWalk), findsOneWidget);
    expect(find.text(AppStrings.poskoOfflineNote), findsOneWidget);
  });
}
