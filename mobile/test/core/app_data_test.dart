import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/config.dart';
import 'package:tel_iseng/core/location/location_service.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/features/hazard/data/magma_map.dart';
import 'package:tel_iseng/features/hazard/models/hazard_summary.dart';

import '../support/fixtures.dart';

class _FixedLocation extends LocationService {
  _FixedLocation([this.position = const LatLng(-7.6, 110.4)]);

  @override
  final LatLng position;
}

Map<String, dynamic> _pack() => {
  'data_version': 'v1',
  'region': {
    'slug': 'magelang-sleman',
    'name': 'Magelang + Sleman',
    'center': [110.4, -7.6],
    'volcano_codes': ['MER'],
  },
  'shelters': [
    {
      'id': 'barak',
      'name': 'Barak A',
      'type': 'shelter',
      'lat': -7.70,
      'lng': 110.42,
      'capacity': 800,
      'address': 'Desa A',
      'active': true,
    },
    {
      'id': 'posko',
      'name': 'Posko 1',
      'type': 'posko',
      'lat': -7.64,
      'lng': 110.39,
      'capacity': 50,
      'address': 'Kec C',
      'needs': 'Air, Masker',
      'active': true,
    },
  ],
  'routes': [
    {
      'id': 'r1',
      'name': 'Jalur A',
      'to_shelter': 'barak',
      'notes': 'Lewat jalan desa',
      'hazard_types': ['volcano'],
      'active': true,
      'geometry': {
        'type': 'LineString',
        'coordinates': [
          [110.43, -7.62],
          [110.42, -7.70],
        ],
      },
      'distance_m': 6900,
      'est_walk_min': 93,
    },
  ],
  'contacts': [
    {
      'id': 'c1',
      'name': 'BPBD',
      'type': 'bpbd',
      'phone': '0800',
      'sms_sos': true,
    },
  ],
  'hazard_zones': [],
};

void main() {
  test('a road report shows at once and leaves when reopened', () async {
    final data = await seededAppData();
    RoadClosure report(String state) => RoadClosure.fromJson({
      'id': 'r1',
      'kind': 'blocked',
      'lat': -7.6,
      'lng': 110.4,
      'state': state,
      'confirmations': 1,
      'clears': 2,
    });

    await data.sync.putClosure(report('pending'));
    expect(data.roadClosures.single.clears, 2);

    await data.sync.putClosure(report('open'));
    expect(data.roadClosures, isEmpty);
  });

  test('far from the pack the plan uses nearby points only', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await store.setJson('sync.magelang-sleman.pack', _pack());
    await store.setJson('evac_points.nearby', {
      'lat': -6.2,
      'lng': 106.82,
      'items': [
        {
          'id': 'osm-1',
          'name': 'Lapangan Banteng',
          'type': 'assembly_point',
          'lat': -6.17,
          'lng': 106.835,
          'active': true,
        },
      ],
    });
    final data = AppData.offline(
      store,
      location: _FixedLocation(const LatLng(-6.2, 106.82)),
    );

    expect(data.shelterById('osm-1')?.name, 'Lapangan Banteng');
    expect(data.evacuationTarget.shelterPoint, const LatLng(-6.17, 106.835));
  });

  test('an old hazard shows its age, not only a clock time', () async {
    final data = await seededAppData();
    final merapi = data.hazards.firstWhere((h) => h.name == 'Gunung Merapi');

    expect(merapi.timeValue, '3 hari lalu');
  });

  test('live data builds hazard cards, evacuation plan and history', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await store.setJson('sync.magelang-sleman.pack', _pack());
    await store.setJson('sync.magelang-sleman.magma', {
      'fetched_at': '2026-12-11T10:00:00Z',
      'volcano_levels': [
        {
          'code': 'MER',
          'name': 'Merapi',
          'level': 3,
          'status': 'Siaga',
          'since': '2026-12-01 08:00:00',
          'lat': -7.5407,
          'lng': 110.4457,
          'danger_radius_km': 7,
          'rekomendasi': 'Jauhi 7 km',
        },
        {
          'code': 'KLD',
          'name': 'Kelud',
          'level': 2,
          'lat': -7.93,
          'lng': 112.31,
        },
      ],
      'latest_earthquake': {
        'id': 'eq1',
        'datetime': '2026-12-11 09:00:00',
        'magnitude': 4.2,
        'kedalaman': '10 km',
        'lat': -8.1,
        'lng': 110.3,
        'berpotensi_tsunami': false,
      },
      'latest_eruption': null,
      'latest_ground_movement': null,
    });

    final data = AppData.offline(store, location: _FixedLocation());
    final hazards = data.hazards;
    expect(
      hazards.map((h) => h.name),
      containsAll(['Gunung Merapi', 'Gempa M 4.2']),
    );
    expect(hazards.any((h) => h.name.contains('Kelud')), isFalse);

    final merapi = hazards.firstWhere((h) => h.kind == HazardKind.volcano);
    expect(merapi.requiresEvacuation, isTrue);
    expect(merapi.safeRadiusKm, 7);
    expect(merapi.scaleValue, 'Level III');
    expect(merapi.officialRoute, hasLength(2));
    expect(merapi.evacTime, '93 mnt');
    expect(merapi.evacCapacity, '800 slot');
    expect(merapi.shelterAddress, contains('Barak A'));

    expect(data.evacuationTarget.name, 'Gunung Merapi');
    expect(data.history, hasLength(2));
    expect(data.contacts.singleWhere((c) => c.id == 'c1').smsSos, isTrue);
    expect(data.shelters, hasLength(2));
  });

  test('tsunami-capable earthquake maps to HazardKind.tsunami', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await store.setJson('sync.magelang-sleman.pack', _pack());
    await store.setJson('sync.magelang-sleman.magma', {
      'volcanoes': <dynamic>[],
      'latest_earthquake': {
        'id': 'eq-tsunami',
        'datetime': '2026-12-11 09:05:00',
        'magnitude': 7.1,
        'kedalaman': '12 km',
        'lat': -8.5,
        'lng': 110.2,
        'berpotensi_tsunami': true,
      },
      'latest_eruption': null,
      'latest_ground_movement': null,
    });

    final data = AppData.offline(store, location: _FixedLocation());
    final tsunami = data.hazards.singleWhere(
      (h) => h.kind == HazardKind.tsunami,
    );
    expect(tsunami.requiresEvacuation, isTrue);
    expect(tsunami.regionLabel, contains('Berpotensi tsunami'));
    expect(data.history.single.summary.kind, HazardKind.tsunami);
  });

  test('fresh route advice drives the evacuation plan', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await store.setJson('sync.magelang-sleman.pack', _pack());
    await store.setJson('route_advice.magelang-sleman', {
      'mode': 'auto',
      'origin': {'lat': -7.6, 'lng': 110.4},
      'options': [
        {
          'rank': 1,
          'destination': {
            'id': 'tk',
            'name': 'Titik Kumpul B',
            'type': 'assembly_point',
            'address': 'Lapangan B',
            'lat': -7.65,
            'lng': 110.41,
            'capacity': 300,
          },
          'distance_m': 4200,
          'duration_s': 300,
          'avoids_hazards': true,
          'reasons': ['Menghindari zona bahaya.'],
          'warnings': [],
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [110.4, -7.61],
              [110.41, -7.65],
            ],
          },
        },
      ],
      'warnings': [],
      'disclaimer': '',
    });
    await store.setInt(
      'route_advice.magelang-sleman.at',
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    final target = AppData.offline(
      store,
      location: _FixedLocation(),
    ).evacuationTarget;
    expect(target.shelterAddress, 'Titik Kumpul B - Lapangan B');
    expect(target.evacTime, '5 mnt');
    expect(target.evacDistance, '4.2 km');
    expect(target.evacCapacity, '300 slot');
    expect(target.officialRoute, hasLength(3));
  });

  test('no magma data gives an honest fallback target', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await store.setJson('sync.magelang-sleman.pack', _pack());
    final data = AppData.offline(store);
    expect(data.hazards, isEmpty);
    expect(data.latestHazard, isNull);
    final target = data.evacuationTarget;
    expect(target.requiresEvacuation, isFalse);
    expect(target.name, 'Data bahaya belum tersedia');
    expect(target.hasHazardData, isFalse);
    expect(target.regionLabel, isEmpty);
    expect(data.mapCenter, AppConfig.indonesiaCenter);
    expect(target.distanceValue, '-');
    expect(target.evacTime, isNull);
  });

  test(
    'evacuation uses a nearby event or the latest nationwide event',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      await store.setJson('sync.magelang-sleman.pack', _pack());
      final now = DateTime.now().toUtc();
      await store.setJson('sync.magelang-sleman.magma', {
        'volcano_levels': [],
        'latest_earthquake': {
          'id': 'palu',
          'datetime': now.subtract(const Duration(hours: 2)).toIso8601String(),
          'lat': -0.9,
          'lng': 119.9,
          'magnitude': 5.2,
          'kabupaten_kota': 'Kota Palu',
        },
        'latest_ground_movement': {
          'id': 'sigi',
          'datetime': now
              .subtract(const Duration(minutes: 15))
              .toIso8601String(),
          'lat': -1.55,
          'lng': 120.05,
          'kabupaten_kota': 'Kabupaten Sigi',
        },
      });

      final nearPalu = AppData.offline(
        store,
        location: _FixedLocation(const LatLng(-0.89, 119.85)),
      );
      expect(nearPalu.evacuationTarget.name, 'Gempa M 5.2');
      expect(nearPalu.evacuationTarget.area, 'Kota Palu');

      final farFromBoth = AppData.offline(store, location: _FixedLocation());
      expect(farFromBoth.evacuationTarget.area, 'Kabupaten Sigi');
      final withoutGps = AppData.offline(store);
      expect(withoutGps.evacuationTarget.area, 'Kabupaten Sigi');
      expect(withoutGps.mapCenter, const LatLng(-1.55, 120.05));
    },
  );

  test('verified phone numbers replace obsolete emergency contacts', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await store.setJson('sync.magelang-sleman.pack', {
      ..._pack(),
      'contacts': [
        {
          'id': 'ct-bpbd',
          'name': 'BPBD Kabupaten (dummy)',
          'type': 'bpbd',
          'phone': '0800-0000-0001',
          'sms_sos': true,
        },
      ],
    });
    final data = AppData.offline(store);
    expect(data.contacts.map((contact) => contact.phone), [
      '112',
      '117',
      '115',
      '110',
      '119',
    ]);
    expect(data.contacts.any((contact) => contact.smsSos), isFalse);

    final jakartaData = AppData.offline(
      store,
      location: _FixedLocation(const LatLng(-6.2088, 106.8456)),
    );
    expect(jakartaData.contacts.first.name, 'Pusdalops BPBD DKI Jakarta');
    expect(jakartaData.contacts.first.phone, '112');

    await store.setJson('sync.magelang-sleman.pack', {
      ..._pack(),
      'region': {
        'slug': 'magelang-sleman',
        'name': 'Magelang + Sleman',
        'bbox': [110.1, -7.8, 110.6, -7.4],
        'center': [110.4, -7.6],
        'volcano_codes': ['MER'],
      },
      'contacts': [
        {
          'id': 'ct-bpbd-magelang',
          'name': 'Pusdalops BPBD Kabupaten Magelang',
          'type': 'bpbd',
          'phone': '0293-789999',
          'sms_sos': false,
        },
        {
          'id': 'ct-bpbd-sleman',
          'name': 'Pusdalops BPBD Kabupaten Sleman',
          'type': 'bpbd',
          'phone': '0821-2510-1212',
          'sms_sos': false,
        },
      ],
    });
    final malangData = AppData.offline(
      store,
      location: _FixedLocation(const LatLng(-7.9797, 112.6304)),
    );
    expect(malangData.contacts.first.name, 'Pusdalops BPBD Malang Raya');
    expect(malangData.contacts.first.phone, '0341-751535');
    expect(
      malangData.contacts.any(
        (c) => c.name.contains('Magelang') || c.name.contains('Sleman'),
      ),
      isFalse,
    );
  });

  test('cleanHtmlText strips Word/HTML tags from MAGMA rekomendasi', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await store.setJson('sync.magelang-sleman.pack', _pack());
    await store.setJson('sync.magelang-sleman.magma', {
      'volcanoes': <dynamic>[],
      'latest_earthquake': {
        'id': 'eq-html',
        'datetime': '2026-12-11 14:54:00',
        'magnitude': 5.4,
        'kedalaman': '10.0',
        'lat': 3.12,
        'lng': 126.57,
        'berpotensi_tsunami': false,
        'rekomendasi': '<p class="MsoNormal" style="text-align: justify;"><span style="color: black;">1. Masyarakat diimbau tenang.</span></p><p class="MsoNormal"><span>2. Periksa bangunan.&nbsp;&amp; waspada.</span></p>',
      },
      'latest_eruption': null,
      'latest_ground_movement': null,
    });

    final data = AppData.offline(store, location: _FixedLocation());
    final eq = data.hazards.singleWhere((h) => h.kind == HazardKind.earthquake);
    expect(
      eq.advisoryText,
      '1. Masyarakat diimbau tenang.\n2. Periksa bangunan. & waspada.',
    );
  });

  test('magmaSummary puts earthquake magnitude in scale and formats location title', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    final data = AppData.offline(store, location: _FixedLocation());
    final summary = data.magmaSummary(
      const MagmaPoint(
        MagmaPointKind.earthquake,
        LatLng(-8.96, 111.16),
        'M5.6 TENGGARA PACITAN',
        name: 'M5.6 TENGGARA PACITAN',
        datetime: '2026-06-27 14:47:00',
      ),
    );
    expect(summary.scaleValue, 'M 5.6');
    expect(summary.name, 'Gempa Tenggara Pacitan');
  });

  test(
    'evacuation shows a nearby volcano with its actual alert status',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      await store.setJson('sync.magelang-sleman.pack', {
        ..._pack(),
        'region': {
          'slug': 'magelang-sleman',
          'name': 'Magelang + Sleman',
          'center': [110.4, -7.6],
          'volcano_codes': ['IBU', 'MER'],
        },
      });
      await store.setJson('sync.magelang-sleman.magma', {
        'fetched_at': '2026-12-11T10:00:00Z',
        'volcano_levels': [
          {
            'code': 'IBU',
            'name': 'Ibu',
            'level': 3,
            'status': 'Siaga',
            'lat': 1.488,
            'lng': 127.63,
          },
          {
            'code': 'MER',
            'name': 'Merapi',
            'level': 3,
            'status': 'Siaga',
            'lat': -7.54,
            'lng': 110.44,
          },
        ],
        'latest_earthquake': null,
        'latest_eruption': null,
        'latest_ground_movement': null,
      });

      final nearMerapi = AppData.offline(
        store,
        location: _FixedLocation(const LatLng(-7.6, 110.4)),
      );
      expect(nearMerapi.evacuationTarget.name, 'Gunung Merapi');

      await store.setJson('sync.magelang-sleman.magma', {
        'fetched_at': '2026-12-11T10:00:00Z',
        'volcano_levels': [
          {
            'code': 'MER',
            'name': 'Merapi',
            'level': 3,
            'status': 'Siaga',
            'lat': -7.54,
            'lng': 110.44,
          },
          {
            'code': 'SMR',
            'name': 'Semeru',
            'level': 4,
            'status': 'Awas',
            'lat': -8.108,
            'lng': 112.922,
          },
        ],
        'latest_earthquake': null,
        'latest_eruption': null,
        'latest_ground_movement': null,
      });
      final nearSemeru = AppData.offline(
        store,
        location: _FixedLocation(const LatLng(-8.11, 112.92)),
      );
      expect(nearSemeru.evacuationTarget.name, 'Gunung Semeru');

      await store.setJson('sync.magelang-sleman.magma', {
        'fetched_at': '2026-12-11T10:00:00Z',
        'volcano_levels': [
          {
            'code': 'MER',
            'name': 'Merapi',
            'level': 2,
            'status': 'Waspada',
            'lat': -7.54,
            'lng': 110.44,
          },
        ],
        'latest_earthquake': null,
        'latest_eruption': null,
        'latest_ground_movement': null,
      });
      final waspadaOnly = AppData.offline(
        store,
        location: _FixedLocation(const LatLng(-7.6, 110.4)),
      );
      expect(waspadaOnly.evacuationTarget.requiresEvacuation, isFalse);
      expect(waspadaOnly.evacuationTarget.name, 'Gunung Merapi');
    },
  );
}
