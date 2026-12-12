import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/strings/app_strings.dart';
import '../../core/motion/motion.dart';
import '../../core/theme/app_theme.dart';
import 'map_compass.dart';
import 'device_location_layer.dart';

class MapControls extends StatelessWidget {
  const MapControls({
    super.key,
    required this.mapController,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onLayersPressed,
    required this.onLocate,
  });

  final MapController mapController;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onLayersPressed;
  final ValueChanged<LatLng> onLocate;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _MapControlButton(
              icon: Icons.my_location,
              semanticLabel: AppStrings.editorUseMyLocation,
              onPressed: () async {
                final point = await locateDevice(context);
                if (context.mounted && point != null) onLocate(point);
              },
            ),
            const SizedBox(width: 10),
            MapCompass(mapController: mapController),
          ],
        ),
        const SizedBox(height: 10),
        _MapControlButton(
          icon: Icons.add,
          semanticLabel: AppStrings.zoomInLabel,
          onPressed: onZoomIn,
        ),
        const SizedBox(height: 10),
        _MapControlButton(
          icon: Icons.remove,
          semanticLabel: AppStrings.zoomOutLabel,
          onPressed: onZoomOut,
        ),
        const SizedBox(height: 10),
        _MapControlButton(
          icon: Icons.layers_outlined,
          semanticLabel: AppStrings.layersLabel,
          onPressed: onLayersPressed,
        ),
      ],
    );
  }
}

class _MapControlButton extends StatelessWidget {
  const _MapControlButton({
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: AppColors.surfaceWhite,
        shape: const CircleBorder(),
        elevation: 3,
        shadowColor: AppColors.shadow,
        child: PressableInkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, size: 22, color: AppColors.textPrimary),
          ),
        ),
      ),
    );
  }
}
