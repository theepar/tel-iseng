import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../../core/models/models.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_text.dart';
import '../../../core/utils/format.dart';
import '../../../shared/widgets/place_card.dart';
import '../../../core/motion/motion.dart';

const shelterColor = Color(0xFF4338CA);

const shelterMinZoom = 12.0;

IconData shelterIcon(String type) => switch (type) {
  'health' => Icons.local_hospital,
  'shelter' => Icons.night_shelter,
  _ => Icons.groups,
};

class ShelterLayer extends StatefulWidget {
  const ShelterLayer({
    super.key,
    required this.shelters,
    required this.onSelect,
    this.selectedId,
  });

  final List<Shelter> shelters;
  final ValueChanged<Shelter> onSelect;
  final String? selectedId;

  @override
  State<ShelterLayer> createState() => _ShelterLayerState();
}

class _ShelterLayerState extends State<ShelterLayer> {
  late Widget _layer = _buildLayer();

  @override
  void didUpdateWidget(covariant ShelterLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.shelters, widget.shelters) ||
        oldWidget.shelters.length != widget.shelters.length ||
        oldWidget.selectedId != widget.selectedId) {
      _layer = _buildLayer();
    }
  }

  Widget _buildLayer() {
    final selectedId = widget.selectedId;
    return MarkerLayer(
      rotate: true,
      markers: [
        for (final s in widget.shelters)
          if (s.type != 'posko')
            Marker(
              point: s.point,
              width: 30,
              height: 30,
              child: Semantics(
                button: true,
                label: s.name,
                child: GestureDetector(
                  onTap: () => widget.onSelect(s),
                  child: Pressable(
                    scale: 0.85,
                    child: Container(
                      decoration: BoxDecoration(
                        color: s.id == selectedId ? shelterColor : Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: shelterColor, width: 2),
                      ),
                      child: Icon(
                        shelterIcon(s.type),
                        size: 16,
                        color: s.id == selectedId ? Colors.white : shelterColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (MapCamera.of(context).zoom < shelterMinZoom) {
      return const SizedBox.shrink();
    }
    return _layer;
  }
}

class ShelterPeekCard extends StatelessWidget {
  const ShelterPeekCard({
    super.key,
    required this.shelter,
    required this.distanceKm,
    required this.onDirections,
  });

  final Shelter shelter;
  final double? distanceKm;
  final VoidCallback onDirections;

  @override
  Widget build(BuildContext context) {
    final distance = distanceKm;
    return PlaceCard(
      title: shelter.name,
      lines: [
        [
          poskoTypeLabel(shelter.type),
          if (distance != null) formatKm(distance),
          if (shelter.capacity > 0)
            '${shelter.capacity} ${AppStrings.shelterCapacity}',
        ].join(' · '),
        shelter.address,
        if (shelter.description.contains('belum diverifikasi'))
          AppStrings.shelterUnverified,
      ],
      actions: [
        FilledButton.icon(
          onPressed: onDirections,
          icon: const Icon(Icons.directions, size: 18),
          label: const Text(AppStrings.shelterDirections),
          style: FilledButton.styleFrom(backgroundColor: AppColors.primaryBlue),
        ),
      ],
    );
  }
}
