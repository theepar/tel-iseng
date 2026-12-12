import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../../core/models/models.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/needs.dart';
import '../../../core/motion/motion.dart';

const poskoMarkerColor = Color(0xFF15803D);

class PoskoMapLayer extends StatelessWidget {
  const PoskoMapLayer({
    super.key,
    required this.forums,
    required this.onSelect,
    this.selectedId,
  });

  final List<PoskoForum> forums;
  final ValueChanged<PoskoForum> onSelect;
  final String? selectedId;

  @override
  Widget build(BuildContext context) {
    return MarkerLayer(
      rotate: true,
      markers: [
        for (final f in forums)
          if (f.open)
            Marker(
              point: f.point,
              width: 40,
              height: 40,
              child: Semantics(
                button: true,
                label: 'Posko ${f.name}',
                child: GestureDetector(
                  onTap: () => onSelect(f),
                  child: Pressable(
                    scale: 0.85,
                    child: Container(
                      decoration: BoxDecoration(
                        color: f.id == selectedId
                            ? poskoMarkerColor
                            : AppColors.surfaceWhite,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: f.id == selectedId
                              ? Colors.white
                              : poskoMarkerColor,
                          width: 2.5,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: AppColors.shadow,
                            blurRadius: 8,
                            offset: Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Icon(
                        Icons.home_work,
                        size: 19,
                        color: f.id == selectedId
                            ? Colors.white
                            : poskoMarkerColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

class PoskoPeekCard extends StatelessWidget {
  const PoskoPeekCard({
    super.key,
    required this.forum,
    required this.distanceKm,
    required this.onOpen,
  });

  final PoskoForum forum;
  final double? distanceKm;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final distance = distanceKm;
    final needs = parseNeeds(forum.needs)
        .where((n) => !n.done)
        .map((n) => n.label)
        .join(', ');
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: AppColors.shadow,
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  forum.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    if (distance != null) formatKm(distance),
                    if (needs.isNotEmpty)
                      '${AppStrings.poskoNeedsLabel}: $needs',
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: onOpen,
            child: const Text(AppStrings.poskoOpenForum),
          ),
        ],
      ),
    );
  }
}
