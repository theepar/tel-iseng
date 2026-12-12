import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/features/hazard/models/hazard_summary.dart';
import 'package:tel_iseng/features/history/data/magma_history.dart';
import 'package:tel_iseng/features/history/data/safety_guide.dart';
import 'package:tel_iseng/features/history/presentation/hazard_zone_info.dart';

void main() {
  test('full history keeps detail, tsunami kind and missing coordinates', () {
    final events = parseMagmaHistory(
      {
        'events': [
          {
            'id': 'q',
            'kind': 'earthquake',
            'datetime': '2026-11-22T14:00:00+09:00',
            'magnitude': 6.5,
            'depth_km': 10,
            'tsunami': true,
            'location': '98 km Melonguane',
            'detail': 'Analisis',
            'advice': 'Tetap tenang',
            'lat': 3.1,
            'lng': 126.5,
          },
          {
            'id': 'm',
            'kind': 'movement',
            'datetime': '2025-01-02T10:00:00+07:00',
            'title': 'Laporan',
            'lat': null,
            'lng': null,
          },
        ],
      },
      now: DateTime.utc(2026, 12, 12),
      user: const LatLng(-7.6, 110.4),
    );

    expect(events.map((e) => e.id), ['eq:q', 'gm:m']);
    expect(events.first.summary.kind, HazardKind.tsunami);
    expect(
      events.first.summary.advisoryText,
      'Kedalaman 10 km\nAnalisis\n\nRekomendasi:\nTetap tenang',
    );
    expect(events.first.distanceKm, greaterThan(1000));
    expect(events.last.summary.center, noLocation);
    expect(events.last.distanceKm, isNull);
    expect(mergeHistory(events, [events.first]).length, 2);
  });

  test('keeps the coverage radius of a report and invents none', () {
    final events = parseMagmaHistory({
      'events': [
        {
          'id': 'v',
          'kind': 'eruption',
          'datetime': '2026-12-09T00:00:00Z',
          'danger_radius_km': 3.5,
        },
        {'id': 'q', 'kind': 'earthquake', 'datetime': '2026-12-08T00:00:00Z'},
      ],
    }, now: DateTime.utc(2026, 12, 12));

    expect(events.map((e) => e.summary.safeRadiusKm), [3.5, 0]);
  });

  test('missing recommendation is said so, landslides get the BNPB guide', () {
    final events = parseMagmaHistory({
      'events': [
        {
          'id': 'm',
          'kind': 'movement',
          'datetime': '2026-11-22T10:00:00+07:00',
        },
        {
          'id': 'v',
          'kind': 'eruption',
          'datetime': '2026-12-09T15:43:00Z',
          'title': 'Ibu',
          'detail':
              'Terekam dengan amplitudo maksimum 28.0 mm dan durasi 49 detik.\n'
              'Erupsi ini terekam dengan amplitudo maksimum 28.0 mm.',
        },
      ],
    }, now: DateTime.utc(2026, 12, 12));

    expect(
      events.first.summary.advisoryText,
      '$noRecommendation\n\n$landslideGuide',
    );
    expect(
      events.last.summary.advisoryText,
      'Terekam dengan amplitudo maksimum 28.0 mm dan durasi 49 detik.'
      '\n\n$noRecommendation',
    );
    expect(
      withoutRepeatedAmplitude(
        'amplitudo maksimum 2 mm\namplitudo maksimum 3 mm',
      ),
      'amplitudo maksimum 2 mm\namplitudo maksimum 3 mm',
    );
  });

  test('hazard zone lines use only what MAGMA returned', () {
    expect(
      hazardZoneLines({
        'earthquake': {'kelas': 'Menengah'},
        'ground_movement': {'unsur': 'Rendah'},
        'tsunami': null,
      }),
      ['Gempa bumi: Menengah', 'Gerakan tanah: kerentanan Rendah'],
    );
    expect(hazardZoneLines({}), isEmpty);
  });
}
