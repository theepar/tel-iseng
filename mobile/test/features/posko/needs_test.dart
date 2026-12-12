import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/core/utils/needs.dart';
import 'package:tel_iseng/features/posko/presentation/posko_forum_screen.dart';

import '../../support/fixtures.dart';

void main() {
  test('need checklist survives a round trip through plain text', () {
    final items = parseNeeds('- Indomie\n- [x] Popok Bayi, selimut');
    expect(items.map((n) => n.label), ['Indomie', 'Popok Bayi', 'selimut']);
    expect(items.map((n) => n.done), [false, true, false]);

    final text = encodeNeeds([items[0].toggled(true), items[1]]);
    expect(text, '- [x] Indomie\n- [x] Popok Bayi');
    expect(parseNeeds(text).every((n) => n.done), isTrue);
    expect(cleanNeedLabel(' air,\n bersih; '), 'air bersih');
  });

  testWidgets('tapping the group name opens posko info', (tester) async {
    AppData.instance = await seededAppData();
    await tester.pumpWidget(
      const MaterialApp(
        home: PoskoForumScreen(
          forumId: 'x:1',
          title: 'Posko Uji',
          needs: '- [x] Indomie\n- Popok',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(AppStrings.poskoInfoHint));
    await tester.pumpAndSettle();

    expect(find.text(AppStrings.poskoDescription), findsOneWidget);
    expect(
      find.text(
        '${AppStrings.poskoNeedsLabel} · 1/2 ${AppStrings.poskoNeedsDone}',
      ),
      findsOneWidget,
    );
    final boxes = tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(boxes.map((b) => b.value), [true, false]);
    expect(boxes.every((b) => b.onChanged == null), isTrue);
    expect(tester.takeException(), isNull);
  });
}
