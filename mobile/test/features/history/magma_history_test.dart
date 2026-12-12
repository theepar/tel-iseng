import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/features/hazard/models/hazard_summary.dart';
import 'package:tel_iseng/features/history/data/magma_history.dart';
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
