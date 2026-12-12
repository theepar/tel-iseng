import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/notifications/simulation_schedule.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/core/theme/app_theme.dart';
import 'package:tel_iseng/features/settings/presentation/settings_screen.dart';

import '../../support/fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  var granted = true;
  var fail = false;
  setUp(() {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls.clear();
    granted = true;
    fail = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'initialize' => true,
        'areNotificationsEnabled' ||
        'requestNotificationsPermission' => granted,
        'getNotificationChannels' => [],
        'zonedSchedule' when fail => throw PlatformException(code: 'failed'),
        _ => null,
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  const key = 'settings.simulation_schedule';
  const weekly = 'Setiap Minggu · 09:00 WIB';
  const monthly = 'Setiap Bulan · Tanggal 1';
  const off = 'Belum dijadwalkan';

  for (final width in [375.0, 768.0, 1440.0]) {
    testWidgets('only one schedule is selected and saved at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 812);
      addTearDown(tester.view.reset);
      AppData.instance = await seededAppData();
      final store = AppData.instance.store;
      await store.setString(key, weekly);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: const SettingsScreen()),
      );

      final tile = find.text('Jadwal Simulasi Evakuasi Berkala');
      final save = find.widgetWithText(FilledButton, 'Simpan jadwal');
      final options = find.byType(RadioListTile<SimulationSchedule>);
      Future<void> open() async {
        await tester.scrollUntilVisible(tile, 200);
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(options, findsNWidgets(3));
        expect(tester.widget<FilledButton>(save).onPressed, isNull);
      }

      void expectSelected(String value) {
        final rows = tester.widgetList<RadioListTile<SimulationSchedule>>(
          options,
        );
        expect(rows.where((row) => row.selected).single.value.label, value);
        expect(
          tester
              .widget<RadioGroup<SimulationSchedule>>(
                find.byType(RadioGroup<SimulationSchedule>),
              )
              .groupValue
              ?.label,
          value,
        );
      }

      await open();
      expectSelected(weekly);
      await tester.tap(
        find.widgetWithText(RadioListTile<SimulationSchedule>, monthly),
      );
      await tester.pumpAndSettle();
      expectSelected(monthly);
      expect(find.textContaining('Simulasi berikutnya'), findsOneWidget);
      expect(store.getString(key), weekly);
      await tester.tap(find.byTooltip(AppStrings.close));
      await tester.pumpAndSettle();
      expect(store.getString(key), weekly);
      expect(calls, isEmpty);

      await open();
      expectSelected(weekly);
      await tester.tap(find.text(monthly));
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(store.getString(key), monthly);
      expect(calls.last.method, 'zonedSchedule');
      await open();
      expectSelected(monthly);
      await tester.tap(find.text(off));
      await tester.pumpAndSettle();
      expectSelected(off);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(store.getString(key), off);
      expect(calls.last.method, 'cancel');
      expect(find.text(off), findsOneWidget);
      await open();
      expectSelected(off);
    });
  }

  test(
    'next Sunday and month start use 09:00 WIB even at the year boundary',
    () {
      final before = DateTime.utc(2026, 12, 13, 1, 59);
      final sunday = SimulationSchedule.weekly.nextAfter(before)!;
      expect(sunday.location.name, 'Asia/Jakarta');
      expect(sunday.hour, 9);
      expect(
        sunday.toUtc().isAtSameMomentAs(DateTime.utc(2026, 12, 13, 2)),
        isTrue,
      );
      expect(SimulationSchedule.weekly.nextAfter(sunday)!.day, 20);
      final january = SimulationSchedule.monthly.nextAfter(before)!;
      expect(january.isAtSameMomentAs(DateTime.utc(2027, 1, 1, 2)), isTrue);
      expect(SimulationSchedule.monthly.nextAfter(january)!.month, 2);
      expect(
        SimulationSchedule.monthly.nextAfter(
          january.subtract(const Duration(minutes: 1)),
        ),
        january,
      );
      expect(SimulationSchedule.off.nextAfter(before), isNull);
    },
  );

  test(
    'restoring, replacing and cancelling use one dedicated Android ID',
    () async {
      final data = await seededAppData();
      await data.restoreSimulation();
      expect(calls, isEmpty);
      await data.store.setString(key, weekly);
      await data.restoreSimulation();
      expect(data.simulationIssue, isNull);
      expect(calls.last.method, 'zonedSchedule');
      final args = calls.last.arguments as Map;
      expect(args['id'], isNegative);
      expect(args['timeZoneName'], 'Asia/Jakarta');
      expect(
        args['matchDateTimeComponents'],
        DateTimeComponents.dayOfWeekAndTime.index,
      );
      expect(args['platformSpecifics']['channelId'], 'siaga_simulation');
      expect(
        args['platformSpecifics']['scheduleMode'],
        'inexactAllowWhileIdle',
      );
      expect(await data.saveSimulation(SimulationSchedule.monthly), isNull);
      expect(
        calls.last.arguments['matchDateTimeComponents'],
        DateTimeComponents.dayOfMonthAndTime.index,
      );
      expect(calls.last.arguments['id'], args['id']);
      granted = false;
      expect(await data.saveSimulation(SimulationSchedule.off), isNull);
      expect(calls.last.method, 'cancel');
      expect(calls.last.arguments['id'], args['id']);
      expect(calls.any((call) => call.method == 'cancelAll'), isFalse);
    },
  );

  test(
    'permission denial and plugin errors preserve the saved schedule',
    () async {
      final data = await seededAppData();
      await data.store.setString(key, weekly);
      granted = false;
      await data.restoreSimulation();
      expect(data.simulationIssue, SimulationIssue.permission);
      expect(
        calls.any((call) => call.method == 'requestNotificationsPermission'),
        isFalse,
      );
      expect(
        await data.saveSimulation(SimulationSchedule.monthly),
        SimulationIssue.permission,
      );
      expect(calls.last.method, 'requestNotificationsPermission');
      expect(data.simulationSchedule, SimulationSchedule.weekly);
      granted = true;
      await data.restoreSimulation();
      expect(data.simulationIssue, isNull);
      fail = true;
      expect(
        await data.saveSimulation(SimulationSchedule.monthly),
        SimulationIssue.failed,
      );
      expect(data.simulationSchedule, SimulationSchedule.weekly);
    },
  );
}
