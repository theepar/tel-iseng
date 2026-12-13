import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/location/location_service.dart';
import 'package:tel_iseng/core/storage/local_store.dart';

class FixedLocation extends LocationService {
  FixedLocation([this.position = const LatLng(-7.6, 110.4)]);

  @override
  final LatLng position;
}

Map<String, dynamic> fixturePack() => {
  'data_version': 'v1',
  'region': {
    'slug': 'magelang-sleman',
    'name': 'Magelang + Sleman',
    'bbox': [110.15, -7.85, 110.6, -7.35],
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
      'id': 'c-bpbd',
      'name': 'Pusdalops Uji',
      'type': 'bpbd',
      'phone': '0274-555000',
      'sms_sos': true,
    },
    {
      'id': 'c-sar',
      'name': 'SAR Uji',
      'type': 'sar',
      'phone': '115',
      'sms_sos': false,
    },
  ],
  'hazard_zones': [],
};

String _wibStamp(Duration ago) {
  final t = DateTime.now().toUtc().add(const Duration(hours: 7)).subtract(ago);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

Map<String, dynamic> fixtureMagma() => {
  'fetched_at': DateTime.now().toUtc().toIso8601String(),
  'volcano_levels': [
    {
      'code': 'MER',
      'name': 'Merapi',
      'level': 3,
      'status': 'Siaga',
      'since': _wibStamp(const Duration(days: 3)),
      'lat': -7.5407,
      'lng': 110.4457,
      'danger_radius_km': 7,
      'rekomendasi': 'Jauhi 7 km',
    },
  ],
  'latest_earthquake': {
    'id': 'eq1',
    'datetime': _wibStamp(const Duration(days: 10)),
    'magnitude': 4.2,
    'kedalaman': '10 km',
    'lat': -8.1,
    'lng': 110.3,
    'berpotensi_tsunami': false,
  },
  'latest_eruption': null,
  'latest_ground_movement': null,
};

Future<AppData> seededAppData({
  bool withPack = true,
  bool withMagma = true,
  LocationService? location,
  http.Client? client,
}) async {
  SharedPreferences.setMockInitialValues({});
  final store = await LocalStore.open();
  if (withPack) {
    await store.setJson('sync.magelang-sleman.pack', fixturePack());
  }
  if (withMagma) {
    await store.setJson('sync.magelang-sleman.magma', fixtureMagma());
  }
  return AppData.offline(
    store,
    location: location ?? FixedLocation(),
    client: client,
  );
}
