import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/features/sos/presentation/sos_sheet.dart';

void main() {
  testWidgets('SOS sheet shows the count only when there is one', (
    tester,
  ) async {
    Future<void> pump(int? count) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SosSheet(key: ValueKey(count), loadCount: () async => count),
        ),
      ),
    );

    await pump(4);
    await tester.pumpAndSettle();
    expect(find.text(sosReceivedText(4)), findsOneWidget);

    await pump(0);
    await tester.pumpAndSettle();
    expect(find.textContaining('SOS diterima server'), findsNothing);
  });
}
