import 'package:flutter/material.dart';

import '../../../core/app_data.dart';
import '../../../core/strings/app_strings.dart';
import '../models/hazard_summary.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/motion/motion.dart';
import '../models/hazard_style.dart';

enum HazardLayerFilter { all, earthquake, volcano, landslide, tsunami }

List<HazardSummary> filterHazardsByLayer(HazardLayerFilter filter) {
  return AppData.instance.hazards.where((hazard) {
    return switch (filter) {
      HazardLayerFilter.all => true,
      HazardLayerFilter.volcano => hazard.kind == HazardKind.volcano,
      HazardLayerFilter.earthquake => hazard.kind == HazardKind.earthquake,
      HazardLayerFilter.landslide => hazard.kind == HazardKind.landslide,
      HazardLayerFilter.tsunami => hazard.kind == HazardKind.tsunami,
    };
  }).toList();
}

void showHazardLayerSheet({
  required BuildContext context,
  required HazardLayerFilter selectedLayer,
  required ValueChanged<HazardLayerFilter> onLayerSelected,
}) {
  final sheetMinHeight = MediaQuery.sizeOf(context).height * 0.31;
  var current = selectedLayer;

  showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: Motion.instance.overlayStyle,
    useRootNavigator: true,
    backgroundColor: AppColors.surfaceWhite,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setModalState) {
          void selectLayer(HazardLayerFilter filter) {
            final next = current == filter ? HazardLayerFilter.all : filter;
            setModalState(() => current = next);
            onLayerSelected(next);
          }

          return ConstrainedBox(
            constraints: BoxConstraints(minHeight: sheetMinHeight),
            child: SizedBox(
              width: double.infinity,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 24, 22, 28),
                  child: Reveal(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          AppStrings.mapLayerTitle,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryBlue,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          AppStrings.mapLayerSubtitle,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            _LayerFilterChip(
                            icon: Icons.layers_outlined,
                            label: 'Tampilkan Semua',
                            selected: current == HazardLayerFilter.all,
                            onTap: () => selectLayer(HazardLayerFilter.all),
                          ),
                          _LayerFilterChip(
                              icon: HazardKind.earthquake.icon,
                              label: AppStrings.layerEarthquake,
                              selected: current == HazardLayerFilter.earthquake,
                              onTap: () =>
                                  selectLayer(HazardLayerFilter.earthquake),
                            ),
                            _LayerFilterChip(
                              icon: HazardKind.volcano.icon,
                              label: AppStrings.layerVolcano,
                              selected: current == HazardLayerFilter.volcano,
                              onTap: () =>
                                  selectLayer(HazardLayerFilter.volcano),
                            ),
                            _LayerFilterChip(
                              icon: HazardKind.landslide.icon,
                              label: AppStrings.layerLandslide,
                              selected: current == HazardLayerFilter.landslide,
                              onTap: () =>
                                  selectLayer(HazardLayerFilter.landslide),
                            ),
                            _LayerFilterChip(
                              icon: HazardKind.tsunami.icon,
                              label: AppStrings.layerTsunami,
                              selected: current == HazardLayerFilter.tsunami,
                              onTap: () =>
                                  selectLayer(HazardLayerFilter.tsunami),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

class _LayerFilterChip extends StatelessWidget {
  const _LayerFilterChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final backgroundColor = selected
        ? AppColors.primaryBlue
        : const Color(0xFFF3F4F6);
    final foregroundColor = selected ? Colors.white : const Color(0xFF374151);

    return Material(
      color: backgroundColor,
      animationDuration: Motion.selectionDuration,
      borderRadius: BorderRadius.circular(20),
      child: PressableInkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: foregroundColor),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: foregroundColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
