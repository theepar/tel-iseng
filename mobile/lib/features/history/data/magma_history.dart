import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/utils/format.dart';
import '../../hazard/data/hazard_text.dart';
import '../../hazard/models/hazard_summary.dart';
import 'safety_guide.dart';

const noLocation = LatLng(0, 0);

List<HazardEvent> parseMagmaHistory(
  Map<String, dynamic> json, {
  required DateTime now,
  LatLng? user,
}) {
  final out = <HazardEvent>[];
  for (final row in (json['events'] as List?) ?? const []) {
    if (row is! Map) continue;
    final at = parseMagmaTime('${row['datetime'] ?? ''}');
    if (at == null) continue;
    final title = '${row['title'] ?? ''}';
    final location = '${row['location'] ?? ''}';
    final detail = '${row['detail'] ?? ''}';
    final recommendation = '${row['advice'] ?? ''}';
    final level = row['level'] is num ? (row['level'] as num).toInt() : 0;
    final tsunami = row['tsunami'] == true;
    final magnitude = row['magnitude'] is num
        ? 'M ${(row['magnitude'] as num).toStringAsFixed(1)}'
        : '';
    final depth = row['depth_km'] is num
        ? 'Kedalaman ${row['depth_km']} km'
        : '';

    final String prefix;
    final HazardKind kind;
    final String name;
    final String region;
    final String status;
    final String scale;
    var advisory = row['kind'] == 'eruption'
        ? withoutRepeatedAmplitude(detail)
        : detail;
    var red = false;
    switch (row['kind']) {
      case 'eruption':
        prefix = 'ven';
        kind = HazardKind.volcano;
        name = 'Erupsi Gunung $title';
        region = location;
        status = level > 0 ? volcanoStatusLabel(level, '') : 'Erupsi';
        scale = level > 0 ? 'Level ${romanLevel(level)}' : 'Erupsi';
        red = level >= 3;
      case 'earthquake':
        prefix = 'eq';
        kind = tsunami ? HazardKind.tsunami : HazardKind.earthquake;
        name = magnitude.isEmpty ? 'Gempa Bumi' : 'Gempa $magnitude';
        region = location.isEmpty ? title : location;
        status = tsunami ? 'Potensi Tsunami' : 'Gempa';
        scale = magnitude.isEmpty ? '-' : magnitude;
        advisory = [depth, detail].where((s) => s.isNotEmpty).join('\n');
        red = tsunami;
      case 'movement':
        prefix = 'gm';
        kind = HazardKind.landslide;
        name = title.isEmpty ? 'Gerakan Tanah' : title;
        region = location;
        status = 'Gerakan Tanah';
        scale = '-';
      default:
        continue;
    }

    final lat = row['lat'];
    final lng = row['lng'];
    final center =
        lat is num && lng is num && lat.abs() <= 90 && lng.abs() <= 180
        ? LatLng(lat.toDouble(), lng.toDouble())
        : noLocation;
    final km = user == null || center == noLocation
        ? null
        : const Distance().as(LengthUnit.Meter, user, center) / 1000;
    advisory = [
      advisory,
      recommendationSection(kind, recommendation),
    ].where((s) => s.isNotEmpty).join('\n\n');
    final clock = center == noLocation
        ? formatDayClock(at, now)
        : '${formatCoords(center)} · ${formatDayClock(at, now)}';

    out.add(
      HazardEvent(
        id: '$prefix:${row['id']}',
        summary: HazardSummary(
          name: name,
          regionLabel: region,
          area: prettyArea(region),
          coordsAndUpdated: clock,
          advisoryText: advisory,
          center: center,
          timeValue: formatRelativeShort(at, now),
          scaleValue: scale,
          distanceValue: km == null ? '—' : formatKm(km),
          kind: kind,
          occurredMinutesAgo: now.difference(at).inMinutes.clamp(0, 1 << 30),
          safeRadiusKm: row['danger_radius_km'] is num
              ? (row['danger_radius_km'] as num).toDouble()
              : 0,
        ),
        statusLabel: status,
        isAlertRed: red,
        timestampLabel: now.difference(at).inHours < 48
            ? formatRelativeDayClock(at, now)
            : formatDayClock(at, now),
        occurredAt: at,
        distanceKm: km,
      ),
    );
  }
  return out;
}

List<HazardEvent> mergeHistory(
  List<HazardEvent> full,
  List<HazardEvent> recent,
) {
  final ids = {for (final e in full) e.id};
  return [...full, ...recent.where((e) => !ids.contains(e.id))];
}

class MagmaHistoryStore {
  MagmaHistoryStore._();

  static const dataKey = 'magma.history';
  static const _timeKey = 'magma.history_fetched';
  static const _every = Duration(minutes: 10);

  static final ValueNotifier<List<HazardEvent>> events = ValueNotifier(
    const [],
  );
  static bool _busy = false;

  static Future<void> load() async {
    final data = AppData.instance;
    final saved = data.store.getMap(dataKey);
    _publish(saved);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final fresh = now - data.store.getInt(_timeKey) < _every.inSeconds;
    if (_busy || (saved != null && fresh)) return;
    _busy = true;
    try {
      final body = (await data.api.get('/api/magma/history')).json;
      if (body is Map<String, dynamic>) {
        await data.store.setJson(dataKey, body);
        await data.store.setInt(_timeKey, now);
        _publish(body);
      }
    } catch (e) {
      debugPrint('magma history unavailable: $e');
    } finally {
      _busy = false;
    }
  }

  static void _publish(Map<String, dynamic>? json) {
    events.value = json == null
        ? const []
        : parseMagmaHistory(
            json,
            now: DateTime.now(),
            user: AppData.instance.gpsPosition,
          );
  }
}
