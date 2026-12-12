import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/accessibility/accessibility.dart';
import '../../../core/app_data.dart';
import '../models/hazard_style.dart';
import 'hazard_text.dart';
import '../models/hazard_summary.dart';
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
    this.name = '',
    this.status = '',
    this.datetime = '',
    this.area = '',
  });

  final MagmaPointKind kind;
  final LatLng point;
  final String label;
  final int level;
  final double radiusKm;
  final bool tsunami;
  final String name;
  final String status;
  final String datetime;
  final String area;
}

List<MagmaPoint> parseMagmaMap(Map<String, dynamic> json) {
  final out = <MagmaPoint>[];
  final regions = {
    for (final row in (json['volcanoes'] as List?) ?? const [])
      if (row is Map) '${row['name']}'.toLowerCase(): '${row['region'] ?? ''}',
  };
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
          name: '${row['name'] ?? row['title'] ?? row['code'] ?? ''}',
          status: '${row['status'] ?? ''}',
          datetime: '${row['datetime'] ?? row['since'] ?? ''}',
          area: prettyArea(switch (kind) {
            MagmaPointKind.volcano => '${row['region'] ?? ''}',
            MagmaPointKind.eruption =>
              regions['${row['title']}'.toLowerCase()] ?? '',
            _ => '${row['title'] ?? ''}',
          }),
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

  static String areaNear(LatLng center) {
    const distance = Distance();
    var best = '';
    var bestM = 1500.0;
    for (final p in points.value) {
      if (p.area.isEmpty) continue;
      final m = distance.as(LengthUnit.Meter, center, p.point);
      if (m < bestM) {
        bestM = m;
        best = p.area;
      }
    }
    return best;
  }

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

Map<int, Color> get _levelColors => Accessibility.instance.colorSafe
    ? const {
        1: Color(0xFF56B4E9),
        2: Color(0xFFE69F00),
        3: Color(0xFFD55E00),
        4: Color(0xFF000000),
      }
    : const {
        1: Color(0xFF2E7D32),
        2: Color(0xFFF9A825),
        3: Color(0xFFEF6C00),
        4: Color(0xFFC62828),
      };

Color magmaLevelColor(int level) => _levelColors[level] ?? Colors.grey;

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
  const MagmaMapLayer({super.key, required this.filter, this.onSelect});

  final HazardLayerFilter filter;
  final ValueChanged<MagmaPoint>? onSelect;

  @override
  State<MagmaMapLayer> createState() => _MagmaMapLayerState();
}

class _MagmaMapLayerState extends State<MagmaMapLayer> {
  @override
  void initState() {
    super.initState();
    MagmaMapStore.load();
  }

  (IconData, Color, double) _style(MagmaPoint p) {
    if (p.tsunami) {
      return (HazardKind.tsunami.icon, HazardKind.tsunami.color, 22);
    }
    return switch (p.kind) {
      MagmaPointKind.volcano => (
        HazardKind.volcano.icon,
        _levelColors[p.level] ?? Colors.grey,
        26,
      ),
      MagmaPointKind.eruption => (
        HazardKind.volcano.icon,
        HazardKind.volcano.color,
        18,
      ),
      MagmaPointKind.earthquake => (
        HazardKind.earthquake.icon,
        HazardKind.earthquake.color,
        18,
      ),
      MagmaPointKind.movement => (
        HazardKind.landslide.icon,
        HazardKind.landslide.color,
        18,
      ),
    };
  }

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
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onSelect?.call(p),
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
