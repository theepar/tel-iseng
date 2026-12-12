import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/strings/app_strings.dart';
import '../../hazard/models/hazard_summary.dart';
import '../../../core/theme/app_theme.dart';
import '../../hazard/presentation/hazard_layer_sheet.dart';
import '../../../shared/widgets/map_controls.dart';
import '../../../shared/widgets/map_compass.dart';
import '../../../core/utils/format.dart';
import '../data/evac_tracker.dart';
import 'route_advice_sheet.dart';
import 'evacuation_navigation_screen.dart';
import '../../../core/motion/motion.dart';

enum EvacuationFilter { route, safeDistance, shelter }

class EvacuationScreen extends StatefulWidget {
  const EvacuationScreen({super.key});

  @override
  State<EvacuationScreen> createState() => _EvacuationScreenState();
}

class _EvacuationScreenState extends State<EvacuationScreen>
    with SingleTickerProviderStateMixin {
  late final TileProvider _tileProvider = AppData.instance.tileProvider();

  final MapController _mapController = MapController();
  late final MapCameraAnimator _camera = MapCameraAnimator(
    _mapController,
    this,
  );

  EvacuationFilter _selectedFilter = EvacuationFilter.shelter;
  HazardLayerFilter _selectedHazardLayer = HazardLayerFilter.all;
  HazardSummary? _selectedHazard = AppData.instance.evacuationTarget;
  bool _userDismissed = false;
  double _dragOffsetY = 0;
  bool _draggingCard = false;

  static const double _minZoom = 4.0;
  static const double _maxZoom = 18.0;
  static const double _initialZoom = 10.5;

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
    setState(() {
      final current = _selectedHazard;
      if (current != null) {
        final data = AppData.instance;
        _selectedHazard =
            data.hazards.where((h) => h.name == current.name).firstOrNull ??
            (data.evacuationTarget.name == current.name
                ? data.evacuationTarget
                : null);
      }
      if (_selectedHazard == null && !_userDismissed) {
        _selectedHazard = AppData.instance.evacuationTarget;
      }
    });
  }

  double _distanceToSelectedKm(HazardSummary hazard, LatLng gps) {
    const distance = Distance();
    return distance.as(LengthUnit.Meter, gps, hazard.center) / 1000.0;
  }

  void _selectHazard(HazardSummary hazard) {
    setState(() {
      _selectedHazard = hazard;
      _dragOffsetY = 0;
    });
    _camera.moveTo(hazard.center, 11.8);
  }

  void _zoomBy(double delta) =>
      _camera.zoomBy(delta, min: _minZoom, max: _maxZoom);

  void _startNavigation() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EvacuationNavigationScreen(hazard: _selectedHazard),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final visibleHazards = filterHazardsByLayer(_selectedHazardLayer);
    final selected = _selectedHazard;
    final hasActiveEvac = selected != null && selected.requiresEvacuation;
    final data = AppData.instance;
    final gps = data.gpsPosition;
    final canNavigate =
        gps != null && (selected?.officialRoute.length ?? 0) >= 2;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            interactionOptions: MapCompass.interactions,
            initialCenter: AppData.instance.mapCenter,
            initialZoom: _initialZoom,
            minZoom: _minZoom,
            maxZoom: _maxZoom,
            onTap: (_, _) {
              if (_selectedHazard != null) {
                setState(() {
                  _selectedHazard = null;
                  _userDismissed = true;
                  _dragOffsetY = 0;
                });
              }
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'id.teliseng.tel_iseng',
              tileProvider: _tileProvider,
            ),
            if (hasActiveEvac &&
                _selectedFilter == EvacuationFilter.route &&
                selected.officialRoute.isNotEmpty)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: selected.officialRoute,
                    strokeWidth: 4.5,
                    color: AppColors.primaryBlue,
                  ),
                ],
              ),
            if (hasActiveEvac &&
                _selectedFilter == EvacuationFilter.safeDistance &&
                selected.safeRadiusKm > 0)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: selected.center,
                    radius: selected.safeRadiusKm * 1000,
                    useRadiusInMeter: true,
                    color: AppColors.iconRed.withValues(alpha: 0.14),
                    borderColor: AppColors.iconRed.withValues(alpha: 0.55),
                    borderStrokeWidth: 2,
                  ),
                ],
              ),
            MarkerLayer(
              rotate: true,
              markers: [
                for (final hazard in visibleHazards)
                  Marker(
                    point: hazard.center,
                    width: 40,
                    height: 40,
                    child: Semantics(
                      button: true,
                      label: 'Pinpoint ${hazard.name}',
                      child: GestureDetector(
                        onTap: () => _selectHazard(hazard),
                        child: Pressable(
                          child: _EvacHazardPin(
                            hazard: hazard,
                            selected: selected?.name == hazard.name,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (gps != null &&
                    hasActiveEvac &&
                    _selectedFilter == EvacuationFilter.safeDistance)
                  Marker(
                    point: gps,
                    width: 26,
                    height: 26,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.primaryBlue,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [
                          BoxShadow(
                            color: AppColors.shadow,
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (hasActiveEvac && selected.shelterPoint != null)
                  Marker(
                    point: selected.shelterPoint!,
                    width: 38,
                    height: 38,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF16A34A),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: const [
                          BoxShadow(
                            color: AppColors.shadow,
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.shield,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
        Positioned(
          top: topPadding + 10,
          left: 16,
          right: 16,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _TopFilterPill(
                label: AppStrings.evacuationPillRoute,
                selected: _selectedFilter == EvacuationFilter.route,
                onTap: () =>
                    setState(() => _selectedFilter = EvacuationFilter.route),
              ),
              const SizedBox(width: 8),
              _TopFilterPill(
                label: AppStrings.evacuationPillSafeDistance,
                selected: _selectedFilter == EvacuationFilter.safeDistance,
                onTap: () => setState(
                  () => _selectedFilter = EvacuationFilter.safeDistance,
                ),
              ),
              const SizedBox(width: 8),
              _TopFilterPill(
                label: AppStrings.evacuationPillShelter,
                selected: _selectedFilter == EvacuationFilter.shelter,
                onTap: () =>
                    setState(() => _selectedFilter = EvacuationFilter.shelter),
              ),
            ],
          ),
        ),
        Positioned(
          top: topPadding + 62,
          left: 14,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text(
              AppStrings.osmAttribution,
              style: TextStyle(fontSize: 10, color: AppColors.textSecondary),
            ),
          ),
        ),
        Positioned(
          top: topPadding + 96,
          left: 14,
          child: Material(
            color: AppColors.primaryBlue,
            elevation: 3,
            shadowColor: AppColors.shadow,
            borderRadius: BorderRadius.circular(22),
            child: PressableInkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: () => showRouteAdviceSheet(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                child: ListenableBuilder(
                  listenable: EvacTracker.instance,
                  builder: (context, _) {
                    final trip = EvacTracker.instance.trip;
                    final label = trip == null
                        ? AppStrings.routeButton
                        : trip.arrived
                        ? AppStrings.tripStageArrived
                        : trip.hasFix
                        ? '${AppStrings.tripActiveButton} · ${formatKm(trip.remainingM / 1000.0)}'
                        : AppStrings.tripActiveButton;
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          trip == null ? Icons.forum : Icons.navigation,
                          size: 17,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: topPadding + 66,
          right: 16,
          child: MapControls(
            mapController: _mapController,
            onZoomIn: () => _zoomBy(1),
            onZoomOut: () => _zoomBy(-1),
            onLayersPressed: () => showHazardLayerSheet(
              context: context,
              selectedLayer: _selectedHazardLayer,
              onLayerSelected: (filter) =>
                  setState(() => _selectedHazardLayer = filter),
            ),
          ),
        ),
        if (selected != null)
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: (_) => setState(() => _draggingCard = true),
              onVerticalDragUpdate: (details) {
                setState(() {
                  _dragOffsetY = (_dragOffsetY + details.delta.dy).clamp(
                    0.0,
                    220.0,
                  );
                });
              },
              onVerticalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                setState(() {
                  _draggingCard = false;
                  if (_dragOffsetY > 48 || velocity > 150) {
                    _selectedHazard = null;
                    _userDismissed = true;
                  }
                  _dragOffsetY = 0;
                });
              },
              onVerticalDragCancel: () => setState(() {
                _draggingCard = false;
                _dragOffsetY = 0;
              }),
              child: VerticalDragFeedback(
                offset: _dragOffsetY,
                dragging: _draggingCard,
                child: !hasActiveEvac
                    ? _NoEvacuationRequiredCard(hazard: selected)
                    : _selectedFilter == EvacuationFilter.safeDistance
                    ? _SafeDistanceGpsCard(
                        hazardName: selected.name,
                        distanceKm: gps == null
                            ? null
                            : _distanceToSelectedKm(selected, gps),
                        safeRadiusKm: selected.safeRadiusKm,
                        userPosition: gps,
                        onStartNavigation: canNavigate
                            ? _startNavigation
                            : null,
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _EvacuationMetricsCard(
                            timeValue: selected.evacTime ?? '—',
                            distanceValue: selected.evacDistance ?? '—',
                            capacityValue: selected.evacCapacity ?? '—',
                          ),
                          const SizedBox(height: 10),
                          _EvacuationRouteCard(
                            title: _selectedFilter == EvacuationFilter.shelter
                                ? AppStrings.evacuationShelterCardTitle
                                : AppStrings.evacuationCardTitle,
                            address:
                                selected.shelterAddress ??
                                'Belum ada titik evakuasi terverifikasi.',
                            routeNote:
                                selected.routeNote ??
                                (gps == null
                                    ? AppStrings.tripNeedLocation
                                    : 'Ikuti arahan petugas setempat.'),
                            onStartNavigation: canNavigate
                                ? _startNavigation
                                : null,
                          ),
                        ],
                      ),
              ),
            ),
          ),
      ],
    );
  }
}

class _TopFilterPill extends StatelessWidget {
  const _TopFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.primaryBlue : AppColors.surfaceWhite,
      animationDuration: Motion.selectionDuration,
      borderRadius: BorderRadius.circular(22),
      elevation: 3,
      shadowColor: AppColors.shadow,
      child: PressableInkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _EvacuationMetricsCard extends StatelessWidget {
  const _EvacuationMetricsCard({
    required this.timeValue,
    required this.distanceValue,
    required this.capacityValue,
  });

  final String timeValue;
  final String distanceValue;
  final String capacityValue;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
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
            child: _EvacMetricSlot(
              icon: Icons.access_time,
              iconColor: const Color(0xFFD97706),
              circleColor: const Color(0xFFFFF4E6),
              value: timeValue,
              label: AppStrings.evacuationMetricTimeLabel,
            ),
          ),
          Expanded(
            child: _EvacMetricSlot(
              icon: Icons.route_outlined,
              iconColor: const Color(0xFFE11D48),
              circleColor: const Color(0xFFFFF1F2),
              value: distanceValue,
              label: AppStrings.evacuationMetricDistanceLabel,
            ),
          ),
          Expanded(
            child: _EvacMetricSlot(
              icon: Icons.shield_outlined,
              iconColor: const Color(0xFF16A34A),
              circleColor: const Color(0xFFECFDF5),
              value: capacityValue,
              label: AppStrings.evacuationMetricCapacityLabel,
            ),
          ),
        ],
      ),
    );
  }
}

class _EvacMetricSlot extends StatelessWidget {
  const _EvacMetricSlot({
    required this.icon,
    required this.iconColor,
    required this.circleColor,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final Color iconColor;
  final Color circleColor;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: circleColor, shape: BoxShape.circle),
          child: Icon(icon, size: 18, color: iconColor),
        ),
        const SizedBox(height: 8),
        Text(
          value,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: AppColors.textMuted,
          ),
        ),
      ],
    );
  }
}

class _EvacuationRouteCard extends StatelessWidget {
  const _EvacuationRouteCard({
    required this.title,
    required this.address,
    required this.routeNote,
    required this.onStartNavigation,
  });

  final String title;
  final String address;
  final String routeNote;
  final VoidCallback? onStartNavigation;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          _RouteInfoRow(
            icon: Icons.location_on_outlined,
            iconColor: const Color(0xFFF59E0B),
            text: address,
          ),
          const SizedBox(height: 8),
          _RouteInfoRow(
            icon: Icons.check_circle,
            iconColor: const Color(0xFF22C55E),
            text: routeNote,
          ),
          const SizedBox(height: 6),
          const Padding(
            padding: EdgeInsets.only(left: 26),
            child: Text(
              AppStrings.evacuationOfficialDisclaimer,
              style: TextStyle(
                fontSize: 10.5,
                fontStyle: FontStyle.italic,
                color: AppColors.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primaryBlue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              onPressed: onStartNavigation,
              icon: const Icon(Icons.near_me, size: 18, color: Colors.white),
              label: const Text(
                AppStrings.evacuationStartButton,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteInfoRow extends StatelessWidget {
  const _RouteInfoRow({
    required this.icon,
    required this.iconColor,
    required this.text,
  });

  final IconData icon;
  final Color iconColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 17, color: iconColor),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12,
              height: 1.38,
              color: AppColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

class _SafeDistanceGpsCard extends StatelessWidget {
  const _SafeDistanceGpsCard({
    required this.hazardName,
    required this.distanceKm,
    required this.safeRadiusKm,
    required this.userPosition,
    required this.onStartNavigation,
  });

  final String hazardName;
  final double? distanceKm;
  final double safeRadiusKm;
  final LatLng? userPosition;
  final VoidCallback? onStartNavigation;

  @override
  Widget build(BuildContext context) {
    final distance = distanceKm;
    final gps = userPosition;
    final outsideRadius = distance != null && safeRadiusKm > 0
        ? distance >= safeRadiusKm
        : null;
    final radiusLabel = safeRadiusKm.toStringAsFixed(1);
    final (badgeBg, badgeFg, badgeIcon, status) = switch (outsideRadius) {
      true => (
        const Color(0xFFDCFCE7),
        const Color(0xFF16A34A),
        Icons.verified_user,
        'Di luar radius $radiusLabel km',
      ),
      false => (
        const Color(0xFFFEE2E2),
        const Color(0xFFDC2626),
        Icons.warning_amber_rounded,
        'Di dalam radius $radiusLabel km',
      ),
      null => (
        const Color(0xFFF1F5F9),
        AppColors.textSecondary,
        Icons.info_outline,
        gps == null
            ? AppStrings.tripNeedLocation
            : 'Radius bahaya belum diketahui',
      ),
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  '${AppStrings.safeDistanceTitle} · $hazardName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(badgeIcon, size: 20, color: badgeFg),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: badgeBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              status,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: badgeFg,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                distance == null ? '—' : '${distance.toStringAsFixed(1)} km',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'dari titik kejadian',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            safeRadiusKm > 0
                ? 'Radius bahaya: $radiusLabel km dari titik kejadian'
                : 'Ikuti arahan petugas setempat.',
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          if (gps != null) ...[
            Text(
              'GPS: ${formatCoords(gps)}',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Color(0xFF16A34A),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                const Text(
                  AppStrings.safeDistanceAutoGps,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ],
          if (outsideRadius == false && onStartNavigation != null) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primaryBlue,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: onStartNavigation,
                icon: const Icon(Icons.near_me, size: 17, color: Colors.white),
                label: const Text(
                  AppStrings.evacuationStartButton,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _NoEvacuationRequiredCard extends StatelessWidget {
  const _NoEvacuationRequiredCard({required this.hazard});

  final HazardSummary hazard;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFE0F0FF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Tidak Ada Status Siaga Evakuasi',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryBlue,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            hazard.name,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${hazard.regionLabel} · ${hazard.advisoryText}',
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _EvacHazardPin extends StatelessWidget {
  const _EvacHazardPin({required this.hazard, required this.selected});

  final HazardSummary hazard;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (hazard.kind) {
      HazardKind.volcano => (Icons.volcano, AppColors.iconRed),
      HazardKind.earthquake => (Icons.waves, AppColors.primaryBlue),
      HazardKind.landslide => (Icons.landslide, const Color(0xFFD97706)),
    };

    return AnimatedScale(
      scale: selected ? 1.18 : 1.0,
      duration: Motion.d(const Duration(milliseconds: 160)),
      child: Container(
        decoration: BoxDecoration(
          color: selected ? color : AppColors.surfaceWhite,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? Colors.white : color,
            width: 2.5,
          ),
          boxShadow: const [
            BoxShadow(
              color: AppColors.shadow,
              blurRadius: 6,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Icon(icon, size: 18, color: selected ? Colors.white : color),
      ),
    );
  }
}
