import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../l10n/app_strings.dart';
import '../models/hazard_summary.dart';
import '../theme/app_theme.dart';
import '../widgets/hazard_info_card.dart';
import '../widgets/map_controls.dart';
import '../widgets/swipe_felt_button.dart';

enum HazardLayerFilter { all, earthquake, volcano, landslide }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final MapController _mapController = MapController();

  HazardLayerFilter _selectedLayer = HazardLayerFilter.all;

  static const double _minZoom = 4.0;
  static const double _maxZoom = 18.0;
  static const double _initialZoom = 10.5;

  void _zoomBy(double delta) {
    final camera = _mapController.camera;
    final nextZoom = (camera.zoom + delta).clamp(_minZoom, _maxZoom);
    _mapController.move(camera.center, nextZoom);
  }

  void _openLayersSheet() {
    final sheetMinHeight = MediaQuery.sizeOf(context).height * 0.31;
    showModalBottomSheet<void>(
      context: context,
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
              setModalState(() => _selectedLayer = filter);
              setState(() => _selectedLayer = filter);
            }

            return ConstrainedBox(
              constraints: BoxConstraints(minHeight: sheetMinHeight),
              child: SizedBox(
                width: double.infinity,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 28),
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
                              icon: Icons.layers,
                              label: AppStrings.layerAll,
                              selected: _selectedLayer == HazardLayerFilter.all,
                              onTap: () => selectLayer(HazardLayerFilter.all),
                            ),
                            _LayerFilterChip(
                              icon: Icons.domain,
                              label: AppStrings.layerEarthquake,
                              selected: _selectedLayer ==
                                  HazardLayerFilter.earthquake,
                              onTap: () =>
                                  selectLayer(HazardLayerFilter.earthquake),
                            ),
                            _LayerFilterChip(
                              icon: Icons.volcano,
                              label: AppStrings.layerVolcano,
                              selected:
                                  _selectedLayer == HazardLayerFilter.volcano,
                              onTap: () =>
                                  selectLayer(HazardLayerFilter.volcano),
                            ),
                            _LayerFilterChip(
                              icon: Icons.landslide,
                              label: AppStrings.layerLandslide,
                              selected:
                                  _selectedLayer == HazardLayerFilter.landslide,
                              onTap: () =>
                                  selectLayer(HazardLayerFilter.landslide),
                            ),
                          ],
                        ),
                      ],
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

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    const summary = HazardSummary.merapiSample;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: summary.center,
            initialZoom: _initialZoom,
            minZoom: _minZoom,
            maxZoom: _maxZoom,
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'id.teliseng.tel_iseng',
            ),
            if (_selectedLayer == HazardLayerFilter.all ||
                _selectedLayer == HazardLayerFilter.volcano)
              MarkerLayer(
                markers: [
                  Marker(
                    point: summary.center,
                    width: 36,
                    height: 36,
                    child: const Icon(
                      Icons.warning_amber_rounded,
                      color: AppColors.iconRed,
                      size: 32,
                    ),
                  ),
                ],
              ),
          ],
        ),
        Positioned(
          top: topPadding + 12,
          left: 14,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text(
              AppStrings.osmAttribution,
              style: TextStyle(
                fontSize: 10,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ),
        Positioned(
          top: topPadding + 52,
          right: 16,
          child: MapControls(
            onZoomIn: () => _zoomBy(1),
            onZoomOut: () => _zoomBy(-1),
            onLayersPressed: _openLayersSheet,
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 16,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              HazardInfoCard(summary: summary),
              SizedBox(height: 10),
              SwipeFeltButton(),
            ],
          ),
        ),
      ],
    );
  }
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
    final backgroundColor =
        selected ? AppColors.primaryBlue : const Color(0xFFF3F4F6);
    final foregroundColor =
        selected ? Colors.white : const Color(0xFF374151);

    return Material(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: foregroundColor,
              ),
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
