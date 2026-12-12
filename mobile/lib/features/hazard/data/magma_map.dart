import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/accessibility/accessibility.dart';
import '../../../core/app_data.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../models/hazard_style.dart';
import 'hazard_text.dart';
import '../models/hazard_summary.dart';
import '../presentation/hazard_layer_sheet.dart';
import '../presentation/hazard_pin.dart';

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

bool magmaPointInPeriod(MagmaPoint p, HazardPeriod period, {DateTime? now}) {
  if (period == HazardPeriod.all || p.kind == MagmaPointKind.volcano) {
    return true;
  }
  final at = parseMagmaTime(p.datetime);
  if (at == null) return false;
  final clock = now ?? DateTime.now();
  return minutesInPeriod(clock.difference(at).inMinutes, period, clock);
}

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
  const MagmaCoverageLayer({
    super.key,
    required this.filter,
    this.hazards = const [],
    this.selected,
  });

  final HazardLayerFilter filter;
  final Iterable<HazardSummary> hazards;
  final HazardSummary? selected;

  static String _at(LatLng p) =>
      '${p.latitude.toStringAsFixed(3)},${p.longitude.toStringAsFixed(3)}';

  static CircleMarker _circle(
    LatLng point,
    double km,
    Color color, {
    bool strong = false,
  }) => CircleMarker(
    point: point,
    radius: km * 1000,
    useRadiusInMeter: true,
    color: color.withValues(alpha: strong ? 0.14 : 0.18),
    borderColor: strong ? color.withValues(alpha: 0.6) : color,
    borderStrokeWidth: strong ? 2 : 1.5,
  );

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<MagmaPoint>>(
      valueListenable: MagmaMapStore.points,
      builder: (context, all, _) {
        final circles = <String, CircleMarker>{
          for (final p in all)
            if (p.kind == MagmaPointKind.volcano &&
                p.radiusKm > 0 &&
                magmaKindVisible(p.kind, filter))
              _at(p.point): _circle(
                p.point,
                p.radiusKm,
                magmaLevelColor(p.level),
              ),
        };
        for (final h in hazards) {
          if (h.safeRadiusKm > 0) {
            circles.putIfAbsent(
              _at(h.center),
              () => _circle(h.center, h.safeRadiusKm, AppColors.iconRed),
            );
          }
        }
        final s = selected;
        if (s != null && s.safeRadiusKm > 0) {
          circles[_at(s.center)] = _circle(
            s.center,
            s.safeRadiusKm,
            AppColors.iconRed,
            strong: true,
          );
        }
        return CircleLayer(circles: circles.values.toList());
      },
    );
  }
}

class MagmaMapLayer extends StatefulWidget {
  const MagmaMapLayer({
    super.key,
    required this.filter,
    this.period = HazardPeriod.all,
    this.onSelect,
  });

  final HazardLayerFilter filter;
  final HazardPeriod period;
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

  (HazardKind, Color, bool) _pinSpec(MagmaPoint p) {
    if (p.tsunami) {
      return (HazardKind.tsunami, HazardKind.tsunami.color, true);
    }
    return switch (p.kind) {
      MagmaPointKind.volcano => (
        HazardKind.volcano,
        _levelColors[p.level] ?? Colors.grey,
        p.level >= 2,
      ),
      MagmaPointKind.eruption => (
        HazardKind.volcano,
        HazardKind.volcano.color,
        true,
      ),
      MagmaPointKind.earthquake => (
        HazardKind.earthquake,
        HazardKind.earthquake.color,
        true,
      ),
      MagmaPointKind.movement => (
        HazardKind.landslide,
        HazardKind.landslide.color,
        true,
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
            if (magmaKindVisible(p.kind, widget.filter, tsunami: p.tsunami) &&
                magmaPointInPeriod(p, widget.period))
              () {
                final (kind, color, animate) = _pinSpec(p);
                return Marker(
                  point: p.point,
                  width: 64,
                  height: 64,
                  child: Semantics(
                    button: true,
                    label: p.label,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.onSelect?.call(p),
                      child: HazardPin.raw(
                        kind: kind,
                        color: color,
                        size: 22,
                        animate: animate,
                      ),
                    ),
                  ),
                );
              }(),
        ],
      ),
    );
  }
}
