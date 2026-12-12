import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/core/utils/format.dart';
import 'package:tel_iseng/features/hazard/data/magma_feed.dart';
import 'package:tel_iseng/features/hazard/presentation/magma_info_cards.dart';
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

  test('every upstream field is kept', () {
    final report = parseMagmaFeed('reports', [
      {
        'gunung_api': {'nama': 'Awu', 'status': 3, 'elevation': '1318.0'},
        'laporan_terakhir': {
          'dibuat_oleh': 'Petugas',
          'klimatologi': {'deskripsi': 'Cerah'},
          'visual': {'foto': 'https://example.test/f.png'},
        },
        'field_baru': 'tetap tampil',
      },
    ]).single;
    final fields = {for (final (path, value) in report.fields) path: value};
    expect(fields.length, 7);
    expect(fields['field_baru'], 'tetap tampil');
    expect(fields['laporan_terakhir.dibuat_oleh'], 'Petugas');
    expect(report.imageUrl, 'https://example.test/f.png');
    expect(magmaFieldLabel('field_baru'), 'field_baru');
  });

  testWidgets('every section renders at large text on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final items = [
      ...parseMagmaFeed('volcano-summary', {
        'latest': [
          {
            'level': 3,
            'status': 'Level III (Siaga)',
            'jumlah': 2,
            'daftar_gunungapi': ['Merapi', 'Semeru'],
          },
        ],
      }),
      ...parseMagmaFeed('statistics', {'var': 14, 'ven': 14, 'vona': 7}),
      ...parseMagmaFeed('highlights', {
        'lapsus': {'context': 'Peningkatan aktivitas', 'date': '2026-12-06'},
      }),
      ...parseMagmaFeed('vona', [
        {'volcano': 'Semeru', 'cu_code': 'ORANGE', 'description': 'Eruption'},
      ]),
      ...parseMagmaFeed('reports', [
        {
          'gunung_api': {'nama': 'Ili Lewotolok', 'status': 2},
          'laporan_terakhir': {'rekomendasi': 'Jauhi kawah'},
        },
      ]),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
          child: Scaffold(
            body: ListView(
              children: [
                MagmaLevelsCard(items: [items[0]]),
                MagmaStatsCard(item: items[1]),
                MagmaHighlightCard(item: items[2]),
                MagmaVonaCard(item: items[3]),
                MagmaReportCard(item: items[4]),
              ],
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Level III (Siaga)'));
    await tester.pump();
    expect(find.text('Merapi'), findsOneWidget);
    await tester.tap(find.text('Baca selengkapnya'));
    await tester.pump();
    expect(find.text('Tutup'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
    expect(find.text('Statistik MAGMA'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('info list keeps all data on the detail page', (tester) async {
    AppData.instance = await seededAppData();
    await AppData.instance.store.setJson('magma.feed.esdm', {
      'fetched_at': '2026-12-12T15:00:00Z',
      'data': {
        'gunung_api': {'code': 'AWU', 'nama': 'Awu'},
      },
    });
    await tester.pumpWidget(const MaterialApp(home: MagmaInfoScreen()));
    await tester.pumpAndSettle();
    expect(find.textContaining('Semua data'), findsNothing);

    await tester.tap(find.text('Daftar gunung api (ESDM)'));
    await tester.pumpAndSettle();

    expect(find.byType(MagmaDetailScreen), findsOneWidget);
    expect(find.text('Semua data (2)'), findsOneWidget);
    expect(find.text(AppStrings.magmaEmpty), findsNothing);
  });

  testWidgets('press release text is read inside the app', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PressReleaseScreen(
          item: const MagmaItem(title: 'Status Awu', route: 'status-awu'),
          load: (route) async => {
            'content': 'Isi untuk $route',
            'letter_number': 'Nomor : 1',
            'documents': [
              {'name': 'Lapsus.pdf', 'url': 'https://example.test/l.pdf'},
            ],
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Status Awu'), findsOneWidget);
    expect(find.text('Isi untuk status-awu'), findsOneWidget);
    expect(find.text('Lapsus.pdf'), findsOneWidget);
    await tester.tap(find.text('Semua data (1)'));
    await tester.pump();
    expect(find.text('Nomor surat'), findsOneWidget);
  });
}
