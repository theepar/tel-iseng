import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/hazard/data/magma_feed.dart';
import 'package:tel_iseng/features/hazard/presentation/magma_info_cards.dart';

Widget _app(Widget child) => MaterialApp(
  home: Scaffold(body: ListView(children: [child])),
);

void main() {
  testWidgets('highlight card opens the full text inside the app', (
    tester,
  ) async {
    final item = parseMagmaFeed('highlights', {
      'lapsus': {
        'context': 'Peningkatan aktivitas Merapi. ' * 12,
        'date': '2026-12-06',
        'url': 'https://example.test/lapsus',
      },
    }).single;
    await tester.pumpWidget(_app(MagmaHighlightCard(item: item)));

    await tester.tap(find.text('Laporan khusus'));
    await tester.pumpAndSettle();

    expect(find.byType(MagmaDetailScreen), findsOneWidget);
    expect(
      find.textContaining('Peningkatan aktivitas Merapi.'),
      findsOneWidget,
    );
    expect(find.text(AppStrings.magmaOpenSource), findsOneWidget);
  });

  testWidgets('vona card shows the whole message in the detail page', (
    tester,
  ) async {
    final item = parseMagmaFeed('vona', [
      {
        'volcano': 'Semeru',
        'cu_code': 'ORANGE',
        'description': 'Eruption at 1200Z',
        'remarks': 'Ash cloud to 3000 m',
      },
    ]).single;
    await tester.pumpWidget(_app(MagmaVonaCard(item: item)));

    await tester.tap(find.text(AppStrings.magmaViewDetail));
    await tester.pumpAndSettle();

    expect(find.byType(MagmaDetailScreen), findsOneWidget);
    expect(find.textContaining('Ash cloud to 3000 m'), findsOneWidget);
  });

  testWidgets('report card expands and opens its detail page', (tester) async {
    final item = parseMagmaFeed('reports', [
      {
        'gunung_api': {'nama': 'Merapi', 'status': 3},
        'laporan_terakhir': {
          'visual': {'deskripsi': 'Asap putih'},
          'gempa': {'deskripsi': '12 gempa guguran'},
          'rekomendasi': 'Jauhi kawah',
        },
      },
    ]).single;
    await tester.pumpWidget(_app(MagmaReportCard(item: item)));

    await tester.tap(find.text('Baca selengkapnya'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.magmaViewDetail));
    await tester.pumpAndSettle();

    expect(find.byType(MagmaDetailScreen), findsOneWidget);
    expect(find.text('Kegempaan'), findsOneWidget);
    expect(find.text('12 gempa guguran'), findsOneWidget);
    expect(find.text('Jauhi kawah'), findsOneWidget);
  });

  testWidgets('camera card shows all data only after opening it', (
    tester,
  ) async {
    final item = parseMagmaFeed('cctv', [
      {'volcano_name': 'Merapi', 'station': 'Pos Babadan'},
    ]).single;
    await tester.pumpWidget(_app(MagmaCctvCard(item: item)));
    expect(find.textContaining('Semua data'), findsNothing);

    await tester.tap(find.text('Merapi'));
    await tester.pumpAndSettle();
    expect(find.byType(MagmaImageViewer), findsOneWidget);
    await tester.tap(find.textContaining('Semua data'));
    await tester.pumpAndSettle();

    expect(find.text('Stasiun'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('image viewer zooms on double tap and resets on the next', (
    tester,
  ) async {
    const item = MagmaItem(
      kind: MagmaKind.cctv,
      title: 'Merapi',
      subtitle: 'Pos Babadan',
    );
    await tester.pumpWidget(
      const MaterialApp(home: MagmaImageViewer(item: item)),
    );
    final viewer = find.byType(InteractiveViewer);
    double scale() => tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!
        .value
        .getMaxScaleOnAxis();

    expect(scale(), 1);
    final at = tester.getCenter(viewer);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(scale(), closeTo(3, 0.01));

    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(scale(), closeTo(1, 0.01));
  });
}
