import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/motion/motion.dart';
import 'package:tel_iseng/main.dart';

import 'support/fixtures.dart';

void main() {
  setUp(() async {
    Motion.instance.reset();
    AppData.instance = await seededAppData();
  });
  tearDown(() => Motion.instance.reset());

  testWidgets('holds the system splash until local data is ready', (
    tester,
  ) async {
    tester.binding.resetFirstFrameSent();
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
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.sendFramesToEngine, isFalse);
    expect(appNavigatorKey.currentState, isNull);
    ready.complete();
    await tester.pump();
    await tester.pump();
    expect(tester.binding.sendFramesToEngine, isTrue);
    expect(find.text('Beranda'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(visible, isTrue);
  });

  testWidgets('shows a retry after a local startup failure in landscape', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.reset);
    tester.binding.resetFirstFrameSent();
    var attempts = 0;
    await tester.pumpWidget(
      TelIsengApp(
        initialize: (_) async {
          if (++attempts == 1) throw StateError('Storage unavailable');
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.binding.sendFramesToEngine, isTrue);
    expect(appNavigatorKey.currentState, isNull);
    await tester.tap(find.textContaining('Coba lagi'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Beranda'), findsOneWidget);
  });
}
