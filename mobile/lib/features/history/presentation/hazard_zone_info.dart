import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/theme/app_theme.dart';

List<String> hazardZoneLines(Map<String, dynamic> data) {
  String? field(String group, List<String> keys) {
    final value = data[group];
    if (value is! Map) return null;
    for (final key in keys) {
      final text = '${value[key] ?? ''}'.trim();
      if (text.isNotEmpty) return text;
    }
    return null;
  }

  final quake = field('earthquake', ['kelas', 'namobj']);
  final movement = field('ground_movement', ['unsur', 'kelas']);
  final tsunami = field('tsunami', ['kelas', 'unsur', 'namobj']);
  final volcano = field('volcano', ['namobj']);
  final remark = field('volcano', ['remark']);
  return [
    if (quake != null) 'Gempa bumi: $quake',
    if (movement != null) 'Gerakan tanah: kerentanan $movement',
    if (tsunami != null) 'Tsunami: $tsunami',
    if (volcano != null)
      'Gunung api $volcano${remark == null ? '' : ': $remark'}',
  ];
}

class HazardZoneInfo extends StatefulWidget {
  const HazardZoneInfo({super.key, required this.point});

  final LatLng point;

  @override
  State<HazardZoneInfo> createState() => _HazardZoneInfoState();
}

class _HazardZoneInfoState extends State<HazardZoneInfo> {
  late final Future<List<String>?> _lines = _load();

  Future<List<String>?> _load() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final body = (await AppData.instance.api.get(
          '/api/magma/hazard-at',
          query: {
            'lat': '${widget.point.latitude}',
            'lng': '${widget.point.longitude}',
          },
        )).json;
        final data = body is Map ? body['data'] : null;
        return data is Map<String, dynamic> ? hazardZoneLines(data) : null;
      } catch (e) {
        debugPrint('hazard zone unavailable: $e');
        if (attempt == 0)
          await Future<void>.delayed(const Duration(seconds: 4));
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<String>?>(
      future: _lines,
      builder: (context, snapshot) {
        final lines = snapshot.data;
        final text = snapshot.connectionState != ConnectionState.done
            ? 'Memuat zona rawan MAGMA…'
            : lines == null
            ? 'Zona rawan MAGMA tidak bisa dimuat.'
            : lines.isEmpty
            ? 'Titik ini di luar zona rawan yang dipetakan MAGMA.'
            : lines.join('\n');
        return Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.surfaceWhite,
            borderRadius: BorderRadius.circular(12),
            boxShadow: const [
              BoxShadow(color: AppColors.shadow, blurRadius: 8),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Zona rawan di titik ini (MAGMA)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                text,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
