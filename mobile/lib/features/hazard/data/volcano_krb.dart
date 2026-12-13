import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../../core/storage/local_store.dart';
import '../models/hazard_summary.dart';

typedef KrbZone = ({
  int level,
  List<LatLng> boundary,
  List<List<LatLng>> holes,
});

class VolcanoKrb {
  const VolcanoKrb(this.zones);

  static final source = Uri.https(
    'gis.bnpb.go.id',
    '/server/rest/services/thematic/KRB_Gunungapi/MapServer/1',
  );
  static const _names = {
    'ARJUNO-WELIRANG': 'ARJUNO WELIRANG',
    'ARJUNO WELIRANG': 'ARJUNO WELIRANG',
    'BROMO': 'BROMO',
    'DIENG': 'DIENG',
    'KELUD': 'KELUD',
    'PAPANDAYAN': 'PAPANDAYAN',
    'TANGKUBAN PARAHU': 'TANGKUBAN PARAHU',
    'TANGKUBAN PERAHU': 'TANGKUBAN PARAHU',
  };
  static final _pending = <String, Future<VolcanoKrb?>>{};

  final List<KrbZone> zones;

  static String? sourceName(HazardSummary? hazard) {
    if (hazard == null ||
        !hazard.hasHazardData ||
        hazard.kind != HazardKind.volcano ||
        (hazard.scaleValue != 'Level I' && hazard.scaleValue != 'Level II')) {
      return null;
    }
    final name = hazard.name.trim().toUpperCase().replaceFirst('GUNUNG ', '');
    return _names[name];
  }

  static Future<VolcanoKrb?> load(
    String name,
    LocalStore store, {
    http.Client? client,
  }) {
    if (!_names.containsValue(name)) return Future.value();
    final key = 'volcano.krb.bnpb.v1.$name';
    final cached = parse(store.getJson(key), name);
    if (cached != null) return Future.value(cached);
    return _pending.putIfAbsent(
      name,
      () => _fetch(name, key, store, client).whenComplete(() {
        _pending.remove(name);
      }),
    );
  }

  static Future<VolcanoKrb?> _fetch(
    String name,
    String key,
    LocalStore store,
    http.Client? client,
  ) async {
    final connection = client ?? http.Client();
    try {
      final uri = source.replace(
        path: '${source.path}/query',
        queryParameters: {
          'f': 'geojson',
          'where': "NAMOBJ = '$name'",
          'outFields': 'NAMOBJ,INDGA',
          'outSR': '4326',
          'resultRecordCount': '40',
        },
      );
      final response = await connection
          .get(uri)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200 ||
          response.bodyBytes.length > 1024 * 1024) {
        return null;
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final coverage = parse(data, name);
      if (coverage != null) await store.setJson(key, data);
      return coverage;
    } on Exception {
      return null;
    } finally {
      if (client == null) connection.close();
    }
  }

  static VolcanoKrb? parse(Object? data, String expectedName) {
    if (data is! Map ||
        data['type'] != 'FeatureCollection' ||
        data['exceededTransferLimit'] == true ||
        data['features'] is! List) {
      return null;
    }
    final zones = <KrbZone>[];
    for (final feature in (data['features'] as List).whereType<Map>()) {
      final props = feature['properties'];
      final geometry = feature['geometry'];
      if (props is! Map || props['NAMOBJ'] != expectedName || geometry is! Map)
        continue;
      final level = props['INDGA'];
      final coordinates = geometry['coordinates'];
      if (level is! int || level < 1 || level > 3 || coordinates is! List)
        continue;
      final polygons = switch (geometry['type']) {
        'Polygon' => [coordinates],
        'MultiPolygon' => coordinates.whereType<List>(),
        _ => const <List>[],
      };
      for (final polygon in polygons) {
        final rings = polygon.map(_ring).toList();
        if (rings.isEmpty || rings.any((ring) => ring == null)) continue;
        zones.add((
          level: level,
          boundary: rings.first!,
          holes: rings.skip(1).whereType<List<LatLng>>().toList(),
        ));
      }
    }
    if (zones.isEmpty) return null;
    zones.sort((a, b) => a.level.compareTo(b.level));
    return VolcanoKrb(zones);
  }

  static List<LatLng>? _ring(Object? raw) {
    if (raw is! List || raw.length < 4) return null;
    final ring = <LatLng>[];
    for (final pair in raw) {
      if (pair is! List ||
          pair.length < 2 ||
          pair[0] is! num ||
          pair[1] is! num)
        return null;
      final lng = (pair[0] as num).toDouble();
      final lat = (pair[1] as num).toDouble();
      if (!lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180)
        return null;
      ring.add(LatLng(lat, lng));
    }
    if (ring.first != ring.last) return null;
    return ring;
  }

  ({double widthKm, double heightKm}) get extent {
    var south = 90.0;
    var north = -90.0;
    var west = 180.0;
    var east = -180.0;
    for (final zone in zones) {
      for (final point in zone.boundary) {
        south = math.min(south, point.latitude);
        north = math.max(north, point.latitude);
        west = math.min(west, point.longitude);
        east = math.max(east, point.longitude);
      }
    }
    const distance = Distance();
    final latitude = (north + south) / 2;
    return (
      widthKm: distance.as(
        LengthUnit.Kilometer,
        LatLng(latitude, west),
        LatLng(latitude, east),
      ),
      heightKm: distance.as(
        LengthUnit.Kilometer,
        LatLng(south, west),
        LatLng(north, west),
      ),
    );
  }
}
