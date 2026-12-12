import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/motion/motion.dart';
import 'package:tel_iseng/main.dart';
import 'package:tel_iseng/shared/widgets/tel_iseng_bottom_nav.dart';

import 'support/fixtures.dart';

void main() {
  const launchLogo = ValueKey('startup-logo');
  final logo = find.byKey(launchLogo);

  setUp(() async {
    Motion.instance.reset();
    AppData.instance = await seededAppData();
  });
  tearDown(() => Motion.instance.reset());

  testWidgets('waits for local data and lands on the home navigation logo', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    final ready = Completer<void>();
    var visible = false;
    await tester.pumpWidget(
      TelIsengApp(
        initialize: (firstScreenVisible) {
          firstScreenVisible.then((_) => visible = true);
          return ready.future;
        },
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('SIAGA'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(appNavigatorKey.currentState, isNull);
    final start = tester.getCenter(logo);
    ready.complete();
    await tester.pump();
    await tester.pump();
    final home = tester.state(find.byType(AppShell));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.getCenter(logo).dy, greaterThan(start.dy));
    await tester.pump(const Duration(milliseconds: 150));
    final target = find.descendant(
      of: find.byType(TelIsengBottomNav),
      matching: find.byType(SiagaLogo),
    );
    expect(tester.getCenter(logo), tester.getCenter(target));
    expect(visible, isFalse);
    await tester.pumpAndSettle();
    expect(visible, isTrue);
    expect(logo, findsNothing);
    expect(tester.state(find.byType(AppShell)), same(home));
    expect(find.text('Beranda'), findsOneWidget);
  });

  testWidgets('skips the transition after a slow start', (tester) async {
    final ready = Completer<void>();
    await tester.pumpWidget(TelIsengApp(initialize: (_) => ready.future));
    await tester.pump(const Duration(seconds: 2));
    ready.complete();
    await tester.pump();
    await tester.pump();
    expect(logo, findsNothing);
    expect(find.text('Beranda'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('skips the transition when motion is disabled at startup', (
    tester,
  ) async {
    await tester.pumpWidget(
      TelIsengApp(initialize: (_) => Motion.instance.setEnabled(false)),
    );
    await tester.pump();
    expect(logo, findsNothing);
    expect(find.text('Beranda'), findsOneWidget);
  });

  testWidgets('allows retry after a local startup failure in landscape', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.reset);
    var attempts = 0;
    await tester.pumpWidget(
      TelIsengApp(
        initialize: (_) async {
          if (++attempts == 1) throw StateError('Storage unavailable');
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(appNavigatorKey.currentState, isNull);
    await tester.tap(find.textContaining('Coba lagi'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Beranda'), findsOneWidget);
  });
}
