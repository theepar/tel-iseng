import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/closures/presentation/closure_layer.dart';

void main() {
  testWidgets('closure card shows the kind and sends both votes', (
    tester,
  ) async {
    final votes = <bool>[];
    final closure = RoadClosure.fromJson({
      'id': 'c1',
      'kind': 'lahar',
      'lat': -7.6,
      'lng': 110.4,
      'state': 'active',
      'confirmations': 3,
      'clears': 1,
      'updated_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'expires_at':
          DateTime.utc(2027, 1, 1, 3, 30).millisecondsSinceEpoch ~/ 1000,
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClosurePeekCard(closure: closure, onVote: votes.add),
        ),
      ),
    );

    expect(find.text(AppStrings.closureLahar), findsOneWidget);
    expect(find.textContaining('3 setuju · 1 tidak setuju'), findsOneWidget);
    expect(find.text(AppStrings.closureUnconfirmed), findsNothing);
    expect(find.text(AppStrings.closureConfirmed), findsOneWidget);
    expect(find.text('${AppStrings.closureUntil} 10:30 WIB'), findsOneWidget);
    await tester.tap(find.text(AppStrings.closureAgree));
    await tester.tap(find.text(AppStrings.closureDisagree));
    expect(votes, [true, false]);
  });

  test('validity level follows agreements minus disagreements', () {
    expect(closureLevelFor(1, 0), 1);
    expect(closureLevelFor(3, 2), 1);
    expect(closureLevelFor(2, 0), 2);
    expect(closureLevelFor(4, 0), 2);
    expect(closureLevelFor(5, 0), 3);
    final old = RoadClosure.fromJson({'id': 'c', 'confirmations': 6});
    expect(old.level, 3);
    final sent = RoadClosure.fromJson({'level': 2, 'confirmations': 9});
    expect(sent.level, 2);
  });

  testWidgets('marker grows and counts confirmations with the level', (
    tester,
  ) async {
    Future<void> show(int confirmations) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ClosureMarker(
            closure: RoadClosure.fromJson({
              'kind': 'flood',
              'confirmations': confirmations,
            }),
            onTap: () {},
          ),
        ),
      ),
    );

    await show(1);
    expect(find.text('1'), findsNothing);
    expect(tester.getSize(find.byType(Container).first).width, 32);

    await show(2);
    expect(find.text('2'), findsOneWidget);

    await show(120);
    expect(find.text('99+'), findsOneWidget);
  });
}
