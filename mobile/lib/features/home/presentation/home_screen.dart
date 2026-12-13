import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/config.dart';
import '../../../core/models/models.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/utils/error_text.dart';
import '../../closures/presentation/closure_layer.dart';
import '../../shelters/presentation/shelter_layer.dart';
import '../../sos/presentation/sos_sheet.dart';
import '../../evacuation/presentation/open_directions.dart';
import '../../hazard/data/magma_map.dart';
import '../../hazard/models/hazard_summary.dart';
import '../../../core/theme/app_theme.dart';
import '../../hazard/presentation/hazard_info_card.dart';
import '../../hazard/presentation/hazard_layer_sheet.dart';
import '../../hazard/presentation/hazard_pin.dart';
import '../../hazard/presentation/magma_info_screen.dart';
import '../../posko/presentation/posko_forum_screen.dart';
import '../../posko/presentation/posko_map_layer.dart';
import '../../../shared/widgets/map_card.dart';
import '../../../shared/widgets/map_controls.dart';
import '../../../shared/widgets/map_compass.dart';
import '../../../shared/widgets/device_location_layer.dart';
import '../../../shared/widgets/freshness_badge.dart';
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
  HazardPeriod _selectedPeriod = HazardPeriod.today;
  HazardSummary? _selectedHazard = AppData.instance.latestHazard;
  bool _userDismissed = false;
  bool _pointSelected = false;
  Object? _place;
  bool _pickingClosure = false;
  bool _voting = false;
  bool _mapReady = false;
  bool _centerOnFirstFix = true;
  LatLng? _lastAutoCenter;

  static const double _minZoom = 4.0;
  static const double _maxZoom = 18.0;
  static const double _initialZoom = 9.8;

  late MapOptions _options;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _options = _buildOptions(MapCompass.interactionsFor(context));
  }

  MapOptions _buildOptions(InteractionOptions interactions) => MapOptions(
    interactionOptions: interactions,
    initialCenter: AppData.instance.mapCenter,
    initialZoom:
        AppData.instance.hasGpsFix ||
            AppData.instance.mapCenter != AppConfig.indonesiaCenter
        ? _initialZoom
        : _minZoom,
    minZoom: _minZoom,
    maxZoom: _maxZoom,
    onMapReady: () {
      _mapReady = true;
      _showFirstFix();
    },
    onPositionChanged: (_, byGesture) {
      if (byGesture) _centerOnFirstFix = false;
    },
    onTap: (_, point) =>
        _pickingClosure ? _reportClosure(point) : _dismissCard(),
    onLongPress: (_, point) => _reportClosure(point),
  );

  @override
  void initState() {
    super.initState();
    AppData.instance.addListener(_onDataChanged);
    MagmaMapStore.points.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    _camera.dispose();
    AppData.instance.removeListener(_onDataChanged);
    MagmaMapStore.points.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (!mounted) return;
    setState(() {
      final place = _place;
      if (place is RoadClosure) {
        _place = AppData.instance.roadClosures
            .where((c) => c.id == place.id)
            .firstOrNull;
      }
      if (!_pointSelected && _place == null && !_userDismissed) {
        _selectedHazard = AppData.instance.latestHazard;
      }
    });
    _showFirstFix();
  }

  void _selectHazard(HazardSummary hazard) {
    _centerOnFirstFix = false;
    setState(() {
      _pointSelected = false;
      _place = null;
      _selectedHazard = hazard;
    });
    _camera.moveTo(hazard.center, _zoomToShow(hazard, 11.5));
  }

  double _zoomToShow(HazardSummary hazard, double zoom) {
    final radius = hazard.safeRadiusKm * 1000;
    if (radius <= 0) return zoom;
    final box = _mapController.camera.nonRotatedSize;
    final side = math.min(box.width, box.height) * 0.8;
    if (side <= 0) return zoom;
    final lat = hazard.center.latitude * math.pi / 180;
    final fit =
        math.log(156543.03 * math.cos(lat) * side / (2 * radius)) / math.ln2;
    return math.max(_minZoom, math.min(zoom, fit));
  }

  void _selectPoint(MagmaPoint point) {
    _centerOnFirstFix = false;
    setState(() {
      _pointSelected = true;
      _place = null;
      _selectedHazard = AppData.instance.magmaSummary(point);
    });
    _camera.moveTo(
      point.point,
      _zoomToShow(_selectedHazard!, _mapController.camera.zoom),
    );
  }

  void _selectPlace(Object place, LatLng point) {
    _centerOnFirstFix = false;
    setState(() {
      _selectedHazard = null;
      _userDismissed = true;
      _place = place;
    });
    _camera.moveTo(point, _mapController.camera.zoom);
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showNotice(SnackBar(content: Text(text)));
  }

  void _openSos() {
    _dismissCard();
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      sheetAnimationStyle: Motion.instance.overlayStyle,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const SosSheet(),
    );
  }

  Future<void> _reportClosure(LatLng point) async {
    setState(() => _pickingClosure = false);
    final kind = await showClosureKindSheet(context);
    if (kind == null) return;
    try {
      await AppData.instance.reportClosure(point: point, kind: kind);
      _toast(AppStrings.closureShown);
    } catch (e) {
      _toast(apiErrorText(e));
    }
  }

  Future<void> _vote(RoadClosure closure, bool blocked) async {
    setState(() => _voting = true);
    try {
      await AppData.instance.voteClosure(closure.id, blocked: blocked);
      _toast(AppStrings.closureVoted);
    } catch (e) {
      _toast(apiErrorText(e));
    } finally {
      if (mounted) setState(() => _voting = false);
    }
  }

  Future<void> _directions(LatLng point, String name) async {
    if (!await openDirections(context, point, name)) {
      _toast(AppStrings.shelterOpenFailed);
    }
  }

  Widget? _placeCard(Object? place) {
    final gps = AppData.instance.gpsPosition;
    final card = switch (place) {
      PoskoForum forum => PoskoPeekCard(
        forum: forum,
        distanceKm: gps == null
            ? null
            : const Distance().as(LengthUnit.Meter, gps, forum.point) / 1000.0,
        onOpen: () => _openForum(forum),
      ),
      RoadClosure closure => ClosurePeekCard(
        closure: closure,
        busy: _voting,
        onVote: (blocked) => _vote(closure, blocked),
      ),
      Shelter shelter => ShelterPeekCard(
        shelter: shelter,
        distanceKm: gps == null
            ? null
            : const Distance().as(LengthUnit.Meter, gps, shelter.point) /
                  1000.0,
        onDirections: () => _directions(shelter.point, shelter.name),
      ),
      _ => null,
    };
    if (card == null) return null;
    return MapCardDrag(
      key: ValueKey(switch (place) {
        PoskoForum forum => 'posko-${forum.id}',
        RoadClosure closure => 'closure-${closure.id}',
        Shelter shelter => 'shelter-${shelter.id}',
        _ => '',
      }),
      onDismiss: _dismissCard,
      child: card,
    );
  }

  void _openForum(PoskoForum forum) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PoskoForumScreen(
          forumId: forum.id,
          title: forum.name,
          subtitle: forum.address,
          needs: forum.needs,
          closed: !forum.open,
        ),
      ),
    );
  }

  void _showFirstFix() {
    if (!_mapReady || !_centerOnFirstFix) return;
    final data = AppData.instance;
    final gps = data.gpsPosition;
    final center = data.mapCenter;
    final point =
        gps ??
        _selectedHazard?.center ??
        (center == AppConfig.indonesiaCenter ? null : center);
    if (point == null || (point == _lastAutoCenter && gps == null)) return;
    _lastAutoCenter = point;
    if (gps != null) _centerOnFirstFix = false;
    _camera.moveTo(point, _initialZoom);
  }

  void _zoomBy(double delta) {
    _centerOnFirstFix = false;
    _camera.zoomBy(delta, min: _minZoom, max: _maxZoom);
  }

  void _dismissCard() {
    if (!mounted || (_selectedHazard == null && _place == null)) return;
    setState(() {
      _selectedHazard = null;
      _place = null;
      _userDismissed = true;
    });
  }

  void _openLayersSheet() {
    showHazardLayerSheet(
      context: context,
      selectedLayer: _selectedLayer,
      onLayerSelected: (filter) => setState(() => _selectedLayer = filter),
      selectedPeriod: _selectedPeriod,
      onPeriodSelected: (period) => setState(() => _selectedPeriod = period),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final visibleHazards = filterHazardsByLayer(
      _selectedLayer,
      period: _selectedPeriod,
    );
    final selectedHazard = _selectedHazard;
    final place = _place;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: _options,
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'id.teliseng.tel_iseng',
              tileProvider: _tileProvider,
              reset: AppData.instance.tileRefreshes,
            ),
            if (selectedHazard != null)
              HazardSelectionCircle(hazard: selectedHazard),
            MagmaMapLayer(
              filter: _selectedLayer,
              period: _selectedPeriod,
              onSelect: _selectPoint,
            ),
            MarkerLayer(
              rotate: true,
              markers: [
                for (final (index, hazard) in visibleHazards.indexed)
                  Marker(
                    key: ValueKey((hazard.name, hazard.center, index)),
                    point: hazard.center,
                    width: 64,
                    height: 64,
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
            ShelterLayer(
              shelters: AppData.instance.shelters,
              selectedId: place is Shelter ? place.id : null,
              onSelect: (s) => _selectPlace(s, s.point),
            ),
            ClosureLayer(
              closures: AppData.instance.roadClosures,
              selectedId: place is RoadClosure ? place.id : null,
              onSelect: (c) => _selectPlace(c, c.point),
            ),
            PoskoMapLayer(
              forums: AppData.instance.poskoForums,
              selectedId: place is PoskoForum ? place.id : null,
              onSelect: (f) => _selectPlace(f, f.point),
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
          top: topPadding + 48,
          left: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: Reveal.list([
              _MapPill(
                icon: Icons.sos_rounded,
                label: AppStrings.sosButton,
                color: AppColors.iconRed,
                onPressed: _openSos,
              ),
              const SizedBox(height: 8),
              _MapPill(
                icon: _pickingClosure ? Icons.close : Icons.add_road,
                label: _pickingClosure
                    ? AppStrings.closurePick
                    : AppStrings.closureReport,
                onPressed: () {
                  _dismissCard();
                  setState(() => _pickingClosure = !_pickingClosure);
                },
              ),
              const SizedBox(height: 8),
              _MapPill(
                icon: Icons.article_outlined,
                label: AppStrings.magmaInfo,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const MagmaInfoScreen(),
                  ),
                ),
              ),
              if (AppData.instance.sync.magma case final status?) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: FreshnessBadge(
                    fetchedAt: AppData.instance.sync.statusAsOf,
                    stale: status.stale,
                  ),
                ),
              ],
            ]),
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
            onLocate: (point) {
              setState(() {
                _pointSelected = false;
                _userDismissed = false;
                _place = null;
                _selectedHazard = AppData.instance.latestHazard;
              });
              _camera.moveTo(point, 14);
            },
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 18,
          child: MapCardTransition(
            child: place != null
                ? _placeCard(place)
                : selectedHazard == null
                ? null
                : HazardInfoCard(
                    key: ValueKey((selectedHazard.name, selectedHazard.center)),
                    summary: selectedHazard,
                    startMinimized: true,
                    fetchedAt: AppData.instance.sync.statusAsOf,
                    stale: AppData.instance.sync.magma?.stale ?? false,
                    onSwipeDown: _dismissCard,
                  ),
          ),
        ),
      ],
    );
  }
}

class _MapPill extends StatelessWidget {
  const _MapPill({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ink = color == null ? AppColors.textPrimary : Colors.white;
    return Material(
      color: color ?? AppColors.surfaceWhite,
      elevation: 3,
      shadowColor: AppColors.shadow,
      borderRadius: BorderRadius.circular(20),
      child: PressableInkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: ink),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
