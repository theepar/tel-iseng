import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/core/theme/app_theme.dart';
import 'package:tel_iseng/features/sos/data/sos_actions.dart';
import 'package:tel_iseng/features/sos/data/sos_contacts.dart';
import 'package:tel_iseng/features/sos/data/sos_message.dart';
import 'package:tel_iseng/features/sos/presentation/sos_contacts_screen.dart';
import 'package:tel_iseng/features/sos/presentation/sos_sheet.dart';

Future<SosContacts> _contacts() async {
  SharedPreferences.setMockInitialValues({});
  return SosContacts(await LocalStore.open());
}

class _FakeActions extends SosActions {
  _FakeActions(this.store);

  final SosContacts store;
  int reports = 0;
  final sent = <({List<String> numbers, String body})>[];
  final chats = <String>[];
  final shared = <String>[];

  @override
  SosContacts contacts() => store;

  @override
  Future<void> report() async => reports++;

  @override
  Future<SosSituation> situation() async => const SosSituation(
    point: LatLng(-7.6, 110.4),
    placeName: 'Jalan Kaliurang, Sleman',
  );

  @override
  Future<bool> sms(List<String> numbers, String body) async {
    sent.add((numbers: numbers, body: body));
    return true;
  }

  @override
  Future<bool> share(String text) async {
    shared.add(text);
    return true;
  }

  @override
  Future<bool> whatsApp(String phone, String text) async {
    chats.add(phone);
    return true;
  }
}

Future<void> _fire(WidgetTester tester) async {
  final hold = await tester.startGesture(
    tester.getCenter(find.text(AppStrings.sosHoldButton)),
  );
  await tester.pump(const Duration(milliseconds: 2100));
  await hold.up();
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await tester.pumpAndSettle();
}

void main() {
  test('phone numbers are normalised or rejected', () {
    expect(normalizePhone('0812-3456-7890'), '+6281234567890');
    expect(normalizePhone('+62 812 3456 7890'), '+6281234567890');
    expect(normalizePhone('6281234567890'), '+6281234567890');
    expect(normalizePhone('+65 8123 4567'), '+6581234567');
    expect(normalizePhone('115'), isNull);
    expect(normalizePhone('12345678901'), isNull);
    expect(normalizePhone('08abc'), isNull);
  });

  test('contacts are stored once per number and capped', () async {
    final store = await _contacts();
    for (var i = 0; i < maxSosContacts; i++) {
      expect(
        await store.save(SosContact(name: 'c$i', phone: '+62812000000$i')),
        isTrue,
      );
    }
    expect(
      await store.save(const SosContact(name: 'x', phone: '+6281299999999')),
      isFalse,
    );
    await store.save(const SosContact(name: 'Ibu', phone: '+628120000000'));
    expect(store.all, hasLength(maxSosContacts));
    expect(store.all.first.name, 'Ibu');
    await store.remove('+628120000000');
    expect(store.all, hasLength(maxSosContacts - 1));
  });

  test('the message carries place, map link and nearby danger', () {
    final text = buildSosMessage(
      const SosSituation(
        point: LatLng(-7.6, 110.4),
        placeName: 'Jalan Kaliurang, Sleman',
        hazards: ['Gunung Merapi Level III (12.0 km)'],
        nearby: 'Posko Turi (2.0 km)',
      ),
      now: DateTime.utc(2026, 12, 13, 5),
      name: 'Déva',
    );
    expect(text, contains('Dari: Dva'));
    expect(text, contains('Waktu: 13 Des 2026 12:00 WIB'));
    expect(text, contains('Lokasi: Jalan Kaliurang, Sleman'));
    expect(text, contains('https://maps.google.com/?q=-7.60000,110.40000'));
    expect(text, contains('Gunung Merapi Level III'));
    expect(text, contains('Posko terdekat: Posko Turi'));
  });

  test('a long message drops the least useful parts first', () {
    final text = buildSosMessage(
      SosSituation(
        point: const LatLng(-7.6, 110.4),
        placeName: 'Jalan ${'panjang ' * 12}',
        hazards: List.filled(3, 'Gempa M 6.1 di lepas pantai (90 km)'),
        nearby: 'Posko ${'besar ' * 10}',
      ),
      now: DateTime.utc(2026, 12, 13),
    );
    expect(text.length, lessThanOrEqualTo(sosMessageLimit));
    expect(text, contains('https://maps.google.com/?q='));
    expect(text, isNot(contains('Dikirim lewat SIAGA.')));
    expect(
      buildSosMessage(const SosSituation(), now: DateTime.utc(2026)),
      contains('Lokasi tidak tersedia.'),
    );
  });

  testWidgets('SOS opens one SMS for every contact after the countdown', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await _contacts();
    await store.save(const SosContact(name: 'Ibu', phone: '+628111111111'));
    await store.save(const SosContact(name: 'Ayah', phone: '+628222222222'));
    final actions = _FakeActions(store);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SosSheet(loadCount: () async => null, actions: actions),
        ),
      ),
    );

    await _fire(tester);

    expect(actions.reports, 1);
    expect(actions.sent.single.numbers, ['+628111111111', '+628222222222']);
    expect(actions.sent.single.body, contains('Jalan Kaliurang, Sleman'));
    await tester.tap(find.text('${AppStrings.sosWhatsApp} Ayah'));
    await tester.tap(find.text(AppStrings.sosShare));
    expect(actions.chats, ['+628222222222']);
    expect(actions.shared, hasLength(1));
  });

  testWidgets('SOS without contacts offers to add them and to share', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final actions = _FakeActions(await _contacts());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SosSheet(loadCount: () async => null, actions: actions),
        ),
      ),
    );

    await _fire(tester);

    expect(actions.sent, isEmpty);
    expect(find.text(AppStrings.sosNoContacts), findsOneWidget);
    expect(find.text(AppStrings.sosShare), findsOneWidget);
  });

  testWidgets('contacts can be typed, picked and removed', (tester) async {
    final store = await _contacts();
    await tester.pumpWidget(
      MaterialApp(
        home: SosContactsScreen(
          contacts: store,
          pick: () async => (name: 'Kakak', phone: '0813 1111 2222'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(AppStrings.sosContactPick));
    await tester.pumpAndSettle();
    expect(find.text('+6281311112222'), findsOneWidget);
    expect(find.text(AppStrings.sosContactAdded), findsOneWidget);

    await tester.tap(find.text(AppStrings.sosContactAdd));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, AppStrings.sosContactPhone),
      '12',
    );
    await tester.tap(find.text(AppStrings.sosContactSave));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.sosContactBadPhone), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, AppStrings.sosContactPhone),
      '081299998888',
    );
    await tester.tap(find.text(AppStrings.sosContactSave));
    await tester.pumpAndSettle();
    expect(store.all, hasLength(2));

    await tester.tap(find.byTooltip(AppStrings.sosContactRemove).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.sosContactRemoveConfirm));
    await tester.pumpAndSettle();
    expect(store.all.single.phone, '+6281299998888');
  });

  for (final width in [375.0, 768.0, 1440.0]) {
    testWidgets('contacts scale to a ${width.toInt()} px layout', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = await _contacts();
      await store.save(
        const SosContact(
          name: 'Kontak keluarga dengan nama yang cukup panjang',
          phone: '+6281234567890',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.5)),
            child: child!,
          ),
          home: SosContactsScreen(contacts: store),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text(AppStrings.sosContactsCapacity(1, maxSosContacts)),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text(AppStrings.sosContactAdd),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.sosContactAdd).hitTestable(), findsOneWidget);
    });
  }
}
