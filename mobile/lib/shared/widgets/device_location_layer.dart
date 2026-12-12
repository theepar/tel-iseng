import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/app_data.dart';
import '../../core/strings/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/motion/motion.dart';

class DeviceLocationLayer extends StatelessWidget {
  const DeviceLocationLayer({super.key});

  @override
  Widget build(BuildContext context) {
    final data = AppData.instance;
    return ListenableBuilder(
      listenable: data,
      builder: (context, _) {
        final point = data.gpsPosition;
        if (point == null) return const SizedBox.shrink();
        return MarkerLayer(
          markers: [
            Marker(
              point: point,
              width: 32,
              height: 32,
              child: IgnorePointer(
                child: Semantics(
                  label: AppStrings.deviceLocationLabel,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.primaryBlue.withValues(alpha: 0.20),
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppColors.primaryBlue,
                          shape: BoxShape.circle,
                          border: Border.fromBorderSide(
                            BorderSide(color: Colors.white, width: 2.5),
                          ),
                        ),
                        child: SizedBox.square(dimension: 18),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

Future<LatLng?> locateDevice(BuildContext context) async {
  final data = AppData.instance;
  if (data.gpsPosition == null) await data.setUseGps(true);
  final point = data.gpsPosition;
  if (point == null && context.mounted) {
    ScaffoldMessenger.of(context).showNotice(
      const SnackBar(content: Text(AppStrings.deviceLocationUnavailable)),
    );
  }
  return point;
}
