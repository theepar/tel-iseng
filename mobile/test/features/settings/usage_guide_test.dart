import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/core/theme/app_theme.dart';
import 'package:tel_iseng/features/settings/presentation/settings_screen.dart';
import 'package:tel_iseng/features/settings/presentation/usage_guide_screen.dart';

import '../../support/fixtures.dart';

void main() {
  testWidgets('checklist supports undo and remembers an empty list', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.reset);
    AppData.instance = await seededAppData();
    final store = AppData.instance.store;
    await store.setJson('settings.checklist', [
      {'label': 'Senter', 'checked': true},
    ]);
    final settings = MaterialApp(
      theme: AppTheme.light,
      home: const SettingsScreen(embedded: true),
    );
    await tester.pumpWidget(settings);
    await tester.tap(find.text(AppStrings.settingsTabChecklist));
    await tester.pumpAndSettle();
    expect(find.text('1/1 siap'), findsOneWidget);

    final remove = find.byTooltip(AppStrings.settingsChecklistRemove('Senter'));
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.settingsChecklistEmpty), findsOneWidget);
    expect(find.text('0/0 siap'), findsOneWidget);
    expect(store.getMapList('settings.checklist'), isEmpty);
    await tester.tap(find.text(AppStrings.settingsChecklistUndo));
    await tester.pumpAndSettle();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );

    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(settings);
    await tester.tap(find.text(AppStrings.settingsTabChecklist));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.settingsChecklistEmpty), findsOneWidget);
  });

  testWidgets(
    'guide opens from Settings, searches steps and preserves the tab',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);
      AppData.instance = await seededAppData();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const SettingsScreen(embedded: true),
        ),
      );
      await tester.tap(find.text(AppStrings.settingsTabChecklist));
      await tester.pumpAndSettle();
      await tester.tap(find.text(UsageGuideScreen.title));
      await tester.pumpAndSettle();
      expect(find.byType(UsageGuideScreen), findsOneWidget);
      expect(find.textContaining('Ketuk pin bencana'), findsOneWidget);

      await tester.tap(find.text('Lokasi dan kompas'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Panah tetap'), findsOneWidget);

      await tester.ensureVisible(find.textContaining('Panah tetap'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Panah tetap'));
      await tester.pumpAndSettle();
      expect(find.text('1/3 langkah', skipOffstage: false), findsOneWidget);

      final walk = find
          .text('Ikuti langkah demi langkah', skipOffstage: false)
          .last;
      await tester.ensureVisible(walk);
      await tester.pumpAndSettle();
      await tester.tap(walk);
      await tester.pumpAndSettle();
      expect(find.textContaining('Langkah 1 dari 3'), findsOneWidget);
      await tester.tap(find.text('Lanjut'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Langkah 2 dari 3'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      final search = find.byType(TextField);
      await tester.drag(find.byType(ListView), const Offset(0, 3000));
      await tester.pumpAndSettle();
      await tester.enterText(search, ' SIMPAN JADWAL ');
      await tester.pumpAndSettle();
      expect(find.byType(ExpansionTile), findsOneWidget);
      expect(find.textContaining('Pengingat latihan'), findsOneWidget);
      await tester.enterText(search, 'xyzabc');
      await tester.pumpAndSettle();
      expect(find.textContaining('Topik tidak ditemukan'), findsOneWidget);
      await tester.tap(find.byTooltip('Hapus pencarian'));
      await tester.pumpAndSettle();
      expect(find.text('Peta dan kartu informasi'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.settingsChecklistTitle), findsOneWidget);
    },
  );
}
