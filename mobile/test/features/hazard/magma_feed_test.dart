import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/core/utils/format.dart';
import 'package:tel_iseng/features/hazard/data/magma_feed.dart';
import 'package:tel_iseng/features/hazard/presentation/magma_info_screen.dart';

import '../../support/fixtures.dart';

void main() {
  test('reads the live feed shapes', () {
    final vona = parseMagmaFeed('vona', [
      {
        'volcano': 'Semeru',
        'cu_code': 'ORANGE',
        'issued_utc': '2026-12-12T12:15:10Z',
        'description': 'Eruption',
        'remarks': null,
        'share': {'url': 'https://example.test/v'},
      },
    ]).single;
    expect(vona.title, 'Semeru · ORANGE');
    expect(vona.body, 'Eruption');
    expect(vona.link, 'https://example.test/v');

    final report = parseMagmaFeed('reports', [
      {
        'gunung_api': {'nama': 'Merapi', 'status': 3},
        'laporan_terakhir': {
          'tanggal': '2026-12-11',
          'gempa': {
            'deskripsi': ['satu', 'dua'],
          },
          'rekomendasi': 'Jauhi sungai',
          'dibuat_oleh': 'Someone',
        },
      },
    ]).single;
    expect(report.subtitle, 'Level III · 11 Des 2026');
    expect(report.body, 'satu\ndua\n\nJauhi sungai');

    final cctv = parseMagmaFeed('cctv', {
      'data': [
        {
          'volcano_name': 'Ambang',
          'station': 'PAMB',
          'urls': ['https://example.test/i.jpg'],
        },
      ],
    }).single;
    expect(cctv.imageUrl, 'https://example.test/i.jpg');

    expect(parseMagmaFeed('highlights', {'lapsus': null}), isEmpty);
    expect(
      parseMagmaFeed('volcano-summary', {
        'latest': [
          {
            'status': 'Level I (Normal)',
            'jumlah': 2,
            'daftar_gunungapi': ['Agung', 'Batur'],
          },
        ],
      }).single.body,
      'Agung, Batur',
    );
  });

  test('date-only values never show an invented clock time', () {
    expect(isDateOnly('2026-12-12'), isTrue);
    expect(isDateOnly('2026-12-06T00:00:00Z'), isTrue);
    expect(isDateOnly('2026-12-12T12:15:10Z'), isFalse);
    final now = DateTime.utc(2026, 12, 12, 16);
    expect(formatDaysAgo(parseMagmaTime('2026-12-12')!, now), 'Hari ini');
    expect(formatDaysAgo(parseMagmaTime('2026-12-11')!, now), 'Kemarin');
    expect(formatDaysAgo(parseMagmaTime('2026-12-06')!, now), '6 hari lalu');
    expect(formatDay(parseMagmaTime('2026-12-06')!, now), '6 Des 2026');
  });

  testWidgets('info screen shows saved items while offline', (tester) async {
    AppData.instance = await seededAppData();
    await AppData.instance.store.setJson('magma.feed.statistics', {
      'fetched_at': '2026-12-12T15:00:00Z',
      'data': {'var': 10, 'ven': 14, 'vona': 7},
    });
    await tester.pumpWidget(const MaterialApp(home: MagmaInfoScreen()));
    await tester.pumpAndSettle();

    expect(find.text(AppStrings.magmaInfo), findsOneWidget);
    expect(find.text('Laporan hari ini'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('press release text is read inside the app', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PressReleaseScreen(
          item: const MagmaItem(title: 'Status Awu', route: 'status-awu'),
          load: (route) async => 'Isi untuk $route',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Status Awu'), findsOneWidget);
    expect(find.text('Isi untuk status-awu'), findsOneWidget);
  });
}
