import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/features/hazard/data/magma_map.dart';
import 'package:tel_iseng/features/hazard/models/hazard_summary.dart';
import 'package:tel_iseng/features/hazard/presentation/hazard_layer_sheet.dart';

void main() {
  test('keeps every valid point and labels it', () {
    final points = parseMagmaMap({
      'volcanoes': [
        {
          'code': 'MER',
          'name': 'Merapi',
          'status': 'Siaga',
          'level': 3,
          'lat': -7.54,
          'lng': 110.44,
        },
        {'code': 'BAD', 'level': 1, 'lat': null, 'lng': 110.0},
      ],
      'ground_movements': [
        {
          'title': 'SLEMAN',
          'datetime': '2026-12-01',
          'lat': -7.6,
          'lng': 110.4,
        },
      ],
      'earthquakes': [
        {'title': 'M5 X', 'lat': 500, 'lng': 1},
      ],
      'eruptions': null,
    });

    expect(points.map((p) => p.kind), [
      MagmaPointKind.movement,
      MagmaPointKind.volcano,
    ]);
    expect(points.first.label, 'SLEMAN · 2026-12-01');
    expect(points.last.label, 'Merapi · Siaga');
    expect(points.last.level, 3);
    expect(points.last.name, 'Merapi');
    expect(points.last.status, 'Siaga');
    expect(points.first.name, 'SLEMAN');
    expect(points.first.datetime, '2026-12-01');
  });

  test('follows the hazard layer filter', () {
    expect(
      magmaKindVisible(MagmaPointKind.eruption, HazardLayerFilter.volcano),
      isTrue,
    );
    expect(
      magmaKindVisible(MagmaPointKind.movement, HazardLayerFilter.earthquake),
      isFalse,
    );
    expect(
      magmaKindVisible(MagmaPointKind.volcano, HazardLayerFilter.tsunami),
      isFalse,
    );
    expect(
      magmaKindVisible(MagmaPointKind.movement, HazardLayerFilter.all),
      isTrue,
    );
  });

  testWidgets('draws coverage only where the data gives a radius', (
    tester,
  ) async {
    addTearDown(() => MagmaMapStore.points.value = const []);
    MagmaMapStore.points.value = parseMagmaMap({
      'volcanoes': [
        {
          'name': 'Merapi',
          'level': 3,
          'lat': -7.54,
          'lng': 110.44,
          'danger_radius_km': 7,
        },
        {
          'name': 'Semeru',
          'level': 3,
          'lat': -8.11,
          'lng': 112.92,
          'danger_radius_km': 13,
        },
        {'name': 'Kelud', 'level': 1, 'lat': -7.93, 'lng': 112.31},
      ],
      'eruptions': [
        {'title': 'Merapi', 'lat': -7.5, 'lng': 110.4, 'danger_radius_km': 5},
      ],
      'earthquakes': [
        {'title': 'M5', 'lat': -8.0, 'lng': 110.0},
      ],
    });
    const picked = HazardSummary(
      name: 'Gunung Merapi',
      regionLabel: '',
      coordsAndUpdated: '',
      advisoryText: '',
      center: LatLng(-7.54, 110.44),
      timeValue: '-',
      scaleValue: '-',
      distanceValue: '-',
      safeRadiusKm: 7,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: FlutterMap(
          options: const MapOptions(
            initialCenter: LatLng(-7.54, 110.44),
            initialZoom: 9,
          ),
          children: const [
            MagmaCoverageLayer(filter: HazardLayerFilter.all, selected: picked),
          ],
        ),
      ),
    );

    final circles = tester
        .widget<CircleLayer>(find.byType(CircleLayer))
        .circles;
    expect(circles.map((c) => c.radius), [7000, 13000]);
    expect(circles.first.borderStrokeWidth, 2);
  });

  test('shows tsunami quakes under the tsunami filter', () {
    final points = parseMagmaMap({
      'earthquakes': [
        {'title': 'M7', 'lat': -8.0, 'lng': 110.0, 'tsunami': true},
      ],
    });

    expect(points.single.tsunami, isTrue);
    expect(
      magmaKindVisible(
        points.single.kind,
        HazardLayerFilter.tsunami,
        tsunami: points.single.tsunami,
      ),
      isTrue,
    );
  });
}
