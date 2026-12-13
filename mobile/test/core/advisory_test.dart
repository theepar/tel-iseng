import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/features/hazard/data/magma_map.dart';
import 'package:tel_iseng/features/history/data/magma_history.dart';
import 'package:tel_iseng/features/history/data/safety_guide.dart';

const _quake = MagmaPoint(
  MagmaPointKind.earthquake,
  LatLng(-8.96, 111.16),
  'M5.6 TENGGARA PACITAN',
  name: 'M5.6 TENGGARA PACITAN',
  datetime: '2026-06-27 14:47:00',
);

const _slide = MagmaPoint(
  MagmaPointKind.movement,
  LatLng(-7.50, 110.20),
  'Longsor',
  name: 'Kab. Magelang',
  datetime: '2026-06-27 14:47:00',
);

Future<AppData> _data({Map<String, dynamic>? magma}) async {
  SharedPreferences.setMockInitialValues({});
  final store = await LocalStore.open();
  if (magma != null) {
    await store.setJson('sync.magelang-sleman.magma', magma);
  }
  return AppData.offline(store);
}

void _history(List<Map<String, dynamic>> rows) {
  MagmaHistoryStore.events.value = parseMagmaHistory({
    'events': rows,
  }, now: DateTime(2026, 6, 28));
}

Map<String, dynamic> _row(
  String kind,
  String datetime,
  double lat,
  double lng,
  String advice,
) => {
  'id': '$kind-$datetime-$lat',
  'kind': kind,
  'datetime': datetime,
  'title': 'Kejadian',
  'location': 'Lokasi',
  'lat': lat,
  'lng': lng,
  'advice': advice,
};

void main() {
  tearDown(() => MagmaHistoryStore.events.value = const []);

  test('a map point never takes the text of another nearby event', () async {
    final data = await _data(
      magma: {
        'volcano_levels': <dynamic>[],
        'latest_earthquake': {
          'id': 'eq-other',
          'datetime': '2026-06-28 01:00:00',
          'lat': -8.97,
          'lng': 111.17,
          'rekomendasi': 'Saran gempa terbaru.',
        },
        'latest_ground_movement': {
          'id': 'gm-other',
          'datetime': '2026-06-28 01:00:00',
          'lat': -7.50,
          'lng': 110.20,
          'rekomendasi': 'Saran longsor lain.',
        },
      },
    );
    _history([
      _row('earthquake', '2026-05-01 09:00:00', -8.96, 111.16, 'Gempa lama.'),
      _row('movement', '2026-06-27 14:47:00', -7.52, 110.22, 'Longsor jauh.'),
    ]);

    for (final point in [_quake, _slide]) {
      final text = data.magmaSummary(point).advisoryText;
      expect(text, isNot(contains('Saran')));
      expect(text, isNot(contains('Gempa lama.')));
      expect(text, isNot(contains('Longsor jauh.')));
      expect(text, contains('Ikuti arahan resmi petugas setempat.'));
    }
    expect(data.magmaSummary(_slide).advisoryText, contains(landslideGuide));
    expect(
      data.magmaSummary(_quake).advisoryText,
      isNot(contains(landslideGuide)),
    );
  });

  test('a map point uses the text of its own event', () async {
    final data = await _data();
    _history([
      _row(
        'earthquake',
        '2026-06-27 14:47:00',
        -8.96,
        111.16,
        'Saran sendiri.',
      ),
    ]);

    expect(data.magmaSummary(_quake).advisoryText, contains('Saran sendiri.'));
  });

  test('the latest MAGMA advice is used for the same event', () async {
    final data = await _data(
      magma: {
        'volcano_levels': <dynamic>[],
        'latest_earthquake': {
          'id': 'eq-same',
          'datetime': '2026-06-27 14:47:00',
          'lat': -8.96,
          'lng': 111.16,
          'rekomendasi': 'Saran resmi kejadian ini.',
        },
      },
    );

    expect(data.magmaSummary(_quake).advisoryText, 'Saran resmi kejadian ini.');
  });
}
