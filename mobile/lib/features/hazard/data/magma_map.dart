import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../presentation/hazard_layer_sheet.dart';

enum MagmaPointKind { volcano, movement, earthquake, eruption }

class MagmaPoint {
  const MagmaPoint(
    this.kind,
    this.point,
    this.label, {
    this.level = 0,
    this.radiusKm = 0,
    this.tsunami = false,
  });

  final MagmaPointKind kind;
  final LatLng point;
  final String label;
  final int level;
  final double radiusKm;
  final bool tsunami;
}

List<MagmaPoint> parseMagmaMap(Map<String, dynamic> json) {
  final out = <MagmaPoint>[];
  void read(String key, MagmaPointKind kind) {
    for (final row in (json[key] as List?) ?? const []) {
      if (row is! Map) continue;
      final lat = row['lat'];
      final lng = row['lng'];
      if (lat is! num || lng is! num || lat.abs() > 90 || lng.abs() > 180) {
        continue;
      }
      final level = row['level'] is num ? (row['level'] as num).toInt() : 0;
      final label = kind == MagmaPointKind.volcano
          ? [
              '${row['name'] ?? row['code']} · ${row['status'] ?? ''}',
              if (row['danger_radius_km'] is num)
                'bahaya hingga ${row['danger_radius_km']} km',
            ].join(' · ')
          : [
              row['title'],
              row['datetime'],
            ].whereType<String>().where((t) => t.isNotEmpty).join(' · ');
      out.add(
        MagmaPoint(
          kind,
          LatLng(lat.toDouble(), lng.toDouble()),
          label,
          level: level,
          tsunami: row['tsunami'] == true,
          radiusKm: row['danger_radius_km'] is num
              ? (row['danger_radius_km'] as num).toDouble()
              : 0,
        ),
      );
    }
  }

  read('ground_movements', MagmaPointKind.movement);
  read('earthquakes', MagmaPointKind.earthquake);
  read('eruptions', MagmaPointKind.eruption);
  read('volcanoes', MagmaPointKind.volcano);
  return out;
}

bool magmaKindVisible(
  MagmaPointKind kind,
  HazardLayerFilter filter, {
  bool tsunami = false,
}) => switch (filter) {
  HazardLayerFilter.all => true,
  HazardLayerFilter.volcano =>
    kind == MagmaPointKind.volcano || kind == MagmaPointKind.eruption,
  HazardLayerFilter.earthquake => kind == MagmaPointKind.earthquake,
  HazardLayerFilter.landslide => kind == MagmaPointKind.movement,
  HazardLayerFilter.tsunami => tsunami,
};

class MagmaMapStore {
  MagmaMapStore._();

  static final ValueNotifier<List<MagmaPoint>> points = ValueNotifier(const []);

  static const _dataKey = 'magma.map';
  static const _timeKey = 'magma.map_fetched';
  static const _every = Duration(minutes: 10);
  static bool _busy = false;

  static Future<void> load() async {
    final data = AppData.instance;
    final saved = data.store.getMap(_dataKey);
    if (saved != null) points.value = parseMagmaMap(saved);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (_busy || now - data.store.getInt(_timeKey) < _every.inSeconds) return;
    _busy = true;
    try {
      final body = (await data.api.get('/api/magma/map')).json;
      if (body is Map<String, dynamic>) {
        await data.store.setJson(_dataKey, body);
        await data.store.setInt(_timeKey, now);
        points.value = parseMagmaMap(body);
      }
    } catch (e) {
      debugPrint('magma map unavailable: $e');
    } finally {
      _busy = false;
    }
  }
}

const _levelColors = {
  1: Color(0xFF2E7D32),
  2: Color(0xFFF9A825),
  3: Color(0xFFEF6C00),
  4: Color(0xFFC62828),
};

class MagmaCoverageLayer extends StatelessWidget {
  const MagmaCoverageLayer({super.key, required this.filter});

  final HazardLayerFilter filter;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<MagmaPoint>>(
      valueListenable: MagmaMapStore.points,
      builder: (context, all, _) => CircleLayer(
        circles: [
          for (final p in all)
            if (p.radiusKm > 0 && magmaKindVisible(p.kind, filter))
              CircleMarker(
                point: p.point,
                radius: p.radiusKm * 1000,
                useRadiusInMeter: true,
                color: (_levelColors[p.level] ?? Colors.grey).withValues(
                  alpha: 0.18,
                ),
                borderColor: _levelColors[p.level] ?? Colors.grey,
                borderStrokeWidth: 1.5,
              ),
        ],
      ),
    );
  }
}

class MagmaMapLayer extends StatefulWidget {
  const MagmaMapLayer({super.key, required this.filter});

  final HazardLayerFilter filter;

  @override
  State<MagmaMapLayer> createState() => _MagmaMapLayerState();
}

class _MagmaMapLayerState extends State<MagmaMapLayer> {
  @override
  void initState() {
    super.initState();
    MagmaMapStore.load();
  }

  (IconData, Color, double) _style(MagmaPoint p) => p.tsunami
      ? (Icons.tsunami, const Color(0xFF00838F), 22)
      : switch (p.kind) {
          MagmaPointKind.volcano => (
            Icons.change_history,
            _levelColors[p.level] ?? Colors.grey,
            26,
          ),
          MagmaPointKind.eruption => (
            Icons.whatshot,
            const Color(0xFFC62828),
            16,
          ),
          MagmaPointKind.earthquake => (
            Icons.sensors,
            const Color(0xFF1565C0),
            18,
          ),
          MagmaPointKind.movement => (
            Icons.landslide,
            const Color(0xFF6D4C41),
            18,
          ),
        };

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<MagmaPoint>>(
      valueListenable: MagmaMapStore.points,
      builder: (context, all, _) => MarkerLayer(
        rotate: true,
        markers: [
          for (final p in all)
            if (magmaKindVisible(p.kind, widget.filter, tsunami: p.tsunami))
              Marker(
                point: p.point,
                width: 30,
                height: 30,
                child: Tooltip(
                  message: p.label,
                  triggerMode: TooltipTriggerMode.tap,
                  child: Icon(
                    _style(p).$1,
                    color: _style(p).$2,
                    size: _style(p).$3,
                    semanticLabel: p.label,
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
