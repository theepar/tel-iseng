import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/posko/presentation/posko_edit_sheet.dart';

void main() {
  Future<List<PoskoEdit?>> open(WidgetTester tester, String needs) async {
    tester.view.physicalSize = const Size(1170, 3600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final posko = CommunityPosko.fromJson({
      'id': 'p1',
      'name': 'Posko Uji',
      'needs': needs,
      'description': 'Lama',
    });
    final results = <PoskoEdit?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => results.add(
                await showModalBottomSheet<PoskoEdit>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => PoskoEditSheet(posko: posko),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return results;
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text(AppStrings.save));
    await tester.pumpAndSettle();
  }

  testWidgets('needs are edited as a checklist and keep their ticks', (
    tester,
  ) async {
    final results = await open(tester, '- [x] selimut\n- air minum');
    expect(find.textContaining('[x]'), findsNothing);
    expect(find.text('1/2 ${AppStrings.poskoNeedsDone}'), findsOneWidget);

    await tester.tap(find.text('air minum'));
    await tester.pumpAndSettle();
    expect(find.text('2/2 ${AppStrings.poskoNeedsDone}'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'popok, susu');
    await tester.tap(find.byTooltip(AppStrings.poskoNeedAddShort));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find
            .ancestor(of: find.text('selimut'), matching: find.byType(InkWell))
            .first,
        matching: find.byTooltip(AppStrings.poskoNeedRemove),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '40');
    await save(tester);

    expect(results.single, (
      needs: '- [x] air minum\n- popok\n- susu',
      description: 'Lama',
      capacity: 40,
    ));
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing only the description keeps the needs text', (
    tester,
  ) async {
    final results = await open(tester, 'air minum, selimut');
    await tester.enterText(find.byType(TextField).at(1), ' Dekat balai desa ');
    await save(tester);

    expect(results.single?.needs, 'air minum, selimut');
    expect(results.single?.description, 'Dekat balai desa');
    expect(results.single?.capacity, 0);
  });

  testWidgets('a need typed but not added is still saved', (tester) async {
    final results = await open(tester, 'selimut');
    await tester.enterText(find.byType(TextField).first, 'tenda');
    await save(tester);

    expect(results.single?.needs, '- selimut\n- tenda');
  });

  testWidgets('a list over the limit is not saved', (tester) async {
    final long = [for (var i = 0; i < 36; i++) '- kebutuhan$i'].join('\n');
    final results = await open(tester, long);
    await tester.enterText(find.byType(TextField).first, 'tambahan lagi');
    await save(tester);

    expect(find.text(AppStrings.poskoNeedsTooLong), findsOneWidget);
    expect(find.byType(PoskoEditSheet), findsOneWidget);
    expect(results, isEmpty);
  });
}
