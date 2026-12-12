import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/features/hazard/data/magma_map.dart';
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
