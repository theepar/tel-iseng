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
      'updated_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClosurePeekCard(closure: closure, onVote: votes.add),
        ),
      ),
    );

    expect(find.text(AppStrings.closureLahar), findsOneWidget);
    expect(
      find.textContaining('3 ${AppStrings.closureConfirmations}'),
      findsOneWidget,
    );
    await tester.tap(find.text(AppStrings.closureStillBlocked));
    await tester.tap(find.text(AppStrings.closureCleared));
    expect(votes, [true, false]);
  });
}
