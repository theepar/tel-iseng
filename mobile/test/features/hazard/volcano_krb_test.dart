import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/features/hazard/data/volcano_krb.dart';
import 'package:tel_iseng/features/hazard/models/hazard_summary.dart';

HazardSummary _bromo(String level) => HazardSummary(
  name: 'Gunung Bromo',
  regionLabel: level,
  coordsAndUpdated: '',
  advisoryText: '',
  center: const LatLng(-7.94, 112.95),
  timeValue: '-',
  scaleValue: level,
  distanceValue: '-',
);

void main() {
  test('published KRB is offered for low alert levels only', () {
    expect(VolcanoKrb.sourceName(_bromo('Level I')), 'BROMO');
    expect(VolcanoKrb.sourceName(_bromo('Level II')), 'BROMO');
    expect(VolcanoKrb.sourceName(_bromo('Level III')), isNull);
    expect(VolcanoKrb.sourceName(_bromo('Level IV')), isNull);
  });

  test('matching KRB polygons and holes survive an offline reopen', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    const boundary = [
      [112.9, -8],
      [113, -8],
      [113, -7.9],
      [112.9, -8],
    ];
    const hole = [
      [112.95, -7.99],
      [112.99, -7.99],
      [112.99, -7.96],
      [112.95, -7.99],
    ];
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      expect(request.url.host, 'gis.bnpb.go.id');
      expect(request.url.queryParameters['where'], "NAMOBJ = 'BROMO'");
      return http.Response(
        jsonEncode({
          'type': 'FeatureCollection',
          'features': [
            {
              'properties': {'NAMOBJ': 'KELUD', 'INDGA': 3},
              'geometry': {
                'type': 'Polygon',
                'coordinates': [boundary],
              },
            },
            {
              'properties': {'NAMOBJ': 'BROMO', 'INDGA': 2},
              'geometry': {
                'type': 'MultiPolygon',
                'coordinates': [
                  [boundary, hole],
                ],
              },
            },
          ],
        }),
        200,
      );
    });
    addTearDown(client.close);
    final coverage = await VolcanoKrb.load('BROMO', store, client: client);
    expect(coverage!.zones.single.level, 2);
    expect(coverage.zones.single.holes, hasLength(1));
    expect(coverage.extent.widthKm, closeTo(11, 0.5));
    final cached = await VolcanoKrb.load('BROMO', store, client: client);
    expect(cached!.zones.single.boundary, coverage.zones.single.boundary);
    expect(requests, 1);
  });
}
