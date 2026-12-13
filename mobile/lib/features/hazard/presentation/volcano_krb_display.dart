import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../../core/app_data.dart';
import '../../../core/theme/app_theme.dart';
import '../data/volcano_krb.dart';
import '../models/hazard_summary.dart';

class VolcanoKrbDisplay extends StatefulWidget {
  const VolcanoKrbDisplay({super.key, required this.hazard, this.mapFallback});

  final HazardSummary hazard;
  final Widget? mapFallback;

  @override
  State<VolcanoKrbDisplay> createState() => _VolcanoKrbDisplayState();
}

class _VolcanoKrbDisplayState extends State<VolcanoKrbDisplay> {
  late String? _name;
  Future<VolcanoKrb?>? _coverage;

  @override
  void initState() {
    super.initState();
    _name = VolcanoKrb.sourceName(widget.hazard);
    _load();
  }

  @override
  void didUpdateWidget(covariant VolcanoKrbDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final name = VolcanoKrb.sourceName(widget.hazard);
    if (name != _name) {
      _name = name;
      _load();
    }
  }

  void _load() {
    final name = _name;
    _coverage = name == null
        ? null
        : VolcanoKrb.load(name, AppData.instance.store);
  }

  @override
  Widget build(BuildContext context) {
    final fallback = widget.mapFallback ?? const SizedBox.shrink();
    if (_coverage == null) return fallback;
    return FutureBuilder<VolcanoKrb?>(
      key: ValueKey(_name),
      future: _coverage,
      builder: (context, snapshot) {
        final coverage = snapshot.data;
        if (coverage == null) return fallback;
        if (widget.mapFallback != null) {
          const colors = {
            1: Color(0xFF9C6709),
            2: Color(0xFFA84C25),
            3: Color(0xFF793D74),
          };
          return Stack(
            children: [
              PolygonLayer(
                polygons: [
                  for (final zone in coverage.zones)
                    Polygon(
                      points: zone.boundary,
                      holePointsList: zone.holes,
                      color: colors[zone.level]!.withValues(alpha: 0.15),
                      borderColor: colors[zone.level]!,
                      borderStrokeWidth: 1.5,
                    ),
                ],
              ),
              if (widget.hazard.safeRadiusKm > 0)
                CircleLayer(
                  circles: [
                    CircleMarker(
                      point: widget.hazard.center,
                      radius: widget.hazard.safeRadiusKm * 1000,
                      useRadiusInMeter: true,
                      color: Colors.transparent,
                      borderColor: AppColors.iconRed,
                      borderStrokeWidth: 2,
                    ),
                  ],
                ),
            ],
          );
        }
        final extent = coverage.extent;
        final width = extent.widthKm.toStringAsFixed(1);
        final height = extent.heightKm.toStringAsFixed(1);
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Peta KRB BNPB · Bentang ≈ $width × $height km.'
            '${widget.hazard.safeRadiusKm > 0 ? ' Garis merah menunjukkan radius rekomendasi.' : ''}',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
        );
      },
    );
  }
}
