import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/posko/presentation/posko_editor_screen.dart';
import 'package:tel_iseng/features/posko/presentation/posko_forum_screen.dart';
import 'package:tel_iseng/features/evacuation/presentation/route_advice_sheet.dart';

import '../../support/fixtures.dart';

void main() {
  setUp(() async {
    AppData.instance = await seededAppData();
  });

  testWidgets('forum screen shows a retry when the backend is unreachable', (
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
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Posko Uji'), findsOneWidget);
    expect(find.text(AppStrings.forumPublicNote), findsOneWidget);
    expect(find.text('selimut'), findsOneWidget);
    expect(find.text(AppStrings.forumLoadFailed), findsOneWidget);
    expect(find.text(AppStrings.forumRetry), findsOneWidget);
  });

  testWidgets('forum screen shows closed banner', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PoskoForumScreen(
          forumId: 'x:1',
          title: 'Posko Uji',
          closed: true,
        ),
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

  testWidgets('editor explains coverage and keeps the draft', (tester) async {
    tester.view.physicalSize = const Size(800, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: PoskoEditorScreen(initialPoint: LatLng(0, 0))),
    );
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.errOutsideRegion), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Posko Uji');
    await tester.tap(find.text(AppStrings.editorShowCoverage));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.editorSubmit));
    await tester.pumpAndSettle();
    expect(find.text('Posko Uji'), findsOneWidget);
    expect(find.text(AppStrings.errOutsideRegion), findsNWidgets(2));
    expect(find.text(AppStrings.errGeneric), findsNothing);
  });

  testWidgets('route sheet shows profile controls', (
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
  });
}
