import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../../core/app_data.dart';
import '../../../core/strings/app_strings.dart';
import '../../hazard/data/magma_map.dart';
import '../../hazard/models/hazard_summary.dart';
import '../../../core/theme/app_theme.dart';
import '../../hazard/presentation/hazard_info_card.dart';
import '../../hazard/presentation/hazard_layer_sheet.dart';
import '../../hazard/presentation/hazard_pin.dart';
import '../../../shared/widgets/map_card.dart';
import '../../../shared/widgets/map_controls.dart';
import '../../../shared/widgets/map_compass.dart';
import '../../../shared/widgets/device_location_layer.dart';
import '../../../core/motion/motion.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  late final TileProvider _tileProvider = AppData.instance.tileProvider();

  final MapController _mapController = MapController();
  late final MapCameraAnimator _camera = MapCameraAnimator(
    _mapController,
    this,
  );

  HazardLayerFilter _selectedLayer = HazardLayerFilter.all;
  HazardSummary? _selectedHazard = AppData.instance.latestHazard;
  bool _userDismissed = false;
  bool _mapReady = false;
  bool _centerOnFirstFix = true;

  static const double _minZoom = 4.0;
  static const double _maxZoom = 18.0;
  static const double _initialZoom = 9.8;

  @override
  void initState() {
    super.initState();
    AppData.instance.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    _camera.dispose();
    AppData.instance.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (!mounted) return;
    _showFirstFix();
    setState(() {
      final current = _selectedHazard;
      if (current != null) {
        _selectedHazard = AppData.instance.hazards
            .where((h) => h.name == current.name)
            .firstOrNull;
      }
      if (_selectedHazard == null && !_userDismissed) {
        _selectedHazard = AppData.instance.latestHazard;
      }
    });
  }

  void _selectHazard(HazardSummary hazard) {
    _centerOnFirstFix = false;
    setState(() => _selectedHazard = hazard);
    _camera.moveTo(hazard.center, 11.5);
  }

  void _showFirstFix() {
    final point = AppData.instance.gpsPosition;
    if (!_mapReady || !_centerOnFirstFix || point == null) return;
    _centerOnFirstFix = false;
    _camera.moveTo(point, _mapController.camera.zoom);
  }

  void _zoomBy(double delta) {
    _centerOnFirstFix = false;
    _camera.zoomBy(delta, min: _minZoom, max: _maxZoom);
  }

  void _dismissCard() {
    if (_selectedHazard == null) return;
    setState(() {
      _selectedHazard = null;
      _userDismissed = true;
    });
  }

  void _openLayersSheet() {
    showHazardLayerSheet(
      context: context,
      selectedLayer: _selectedLayer,
      onLayerSelected: (filter) => setState(() => _selectedLayer = filter),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final visibleHazards = filterHazardsByLayer(_selectedLayer);
    final selectedHazard = _selectedHazard;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            interactionOptions: MapCompass.interactions,
            initialCenter:
                AppData.instance.gpsPosition ?? AppData.instance.mapCenter,
            initialZoom: _initialZoom,
            minZoom: _minZoom,
            maxZoom: _maxZoom,
            onMapReady: () {
              _mapReady = true;
              _showFirstFix();
            },
            onPositionChanged: (_, byGesture) {
              if (byGesture) _centerOnFirstFix = false;
            },
            onTap: (_, _) => _dismissCard(),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'id.teliseng.tel_iseng',
              tileProvider: _tileProvider,
            ),
            MagmaCoverageLayer(filter: _selectedLayer),
            MagmaMapLayer(filter: _selectedLayer),
            MarkerLayer(
              rotate: true,
              markers: [
                for (final hazard in visibleHazards)
                  Marker(
                    point: hazard.center,
                    width: 68,
                    height: 68,
                    child: Semantics(
                      button: true,
                      label: 'Pinpoint ${hazard.name}',
                      child: GestureDetector(
                        onTap: () => _selectHazard(hazard),
                        child: Pressable(
                          child: HazardPin(
                            hazard: hazard,
                            selected: selectedHazard?.name == hazard.name,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const DeviceLocationLayer(),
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
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
        ),
        Positioned(
          top: topPadding + 52,
          right: 16,
          child: MapControls(
            mapController: _mapController,
            onZoomIn: () => _zoomBy(1),
            onZoomOut: () => _zoomBy(-1),
            onLayersPressed: _openLayersSheet,
            onLocate: (point) => _camera.moveTo(point, 14),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 18,
          child: MapCardTransition(
            child: selectedHazard == null
                ? null
                : HazardInfoCard(
                    key: ValueKey((selectedHazard.name, selectedHazard.center)),
                    summary: selectedHazard,
                    startMinimized: true,
                    fetchedAt: AppData.instance.sync.magma?.fetchedAt,
                    stale: AppData.instance.sync.magma?.stale ?? false,
                    onSwipeDown: _dismissCard,
                  ),
          ),
        ),
      ],
    );
  }
}
