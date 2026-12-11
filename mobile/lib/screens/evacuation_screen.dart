import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../l10n/app_strings.dart';
import '../theme/app_theme.dart';
import '../widgets/map_controls.dart';
import 'evacuation_navigation_screen.dart';

enum EvacuationFilter { route, safeDistance, shelter }

class EvacuationScreen extends StatefulWidget {
  const EvacuationScreen({super.key});

  @override
  State<EvacuationScreen> createState() => _EvacuationScreenState();
}

class _EvacuationScreenState extends State<EvacuationScreen> {
  final MapController _mapController = MapController();

  EvacuationFilter _selectedFilter = EvacuationFilter.shelter;

  static const double _minZoom = 4.0;
  static const double _maxZoom = 18.0;
  static const double _initialZoom = 12.5;
  static const double _safeRadiusKm = 7.0;

  static const LatLng _merapiPeak = LatLng(-7.5407, 110.4457);
  static const LatLng _userPosition = LatLng(-7.6267, 110.4567);

  // Glagaharjo shelter & sample official route near Merapi (Sleman)
  static const LatLng _shelterPoint = LatLng(-7.6267, 110.4567);
  static const List<LatLng> _officialRoute = [
    LatLng(-7.5880, 110.4480),
    LatLng(-7.6040, 110.4515),
    LatLng(-7.6165, 110.4545),
    _shelterPoint,
  ];

  double get _distanceFromHazardKm {
    const distance = Distance();
    return distance.as(LengthUnit.Meter, _userPosition, _merapiPeak) / 1000.0;
  }

  void _zoomBy(double delta) {
    final camera = _mapController.camera;
    final nextZoom = (camera.zoom + delta).clamp(_minZoom, _maxZoom);
    _mapController.move(camera.center, nextZoom);
  }

  void _startNavigation() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const EvacuationNavigationScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: const MapOptions(
            initialCenter: _shelterPoint,
            initialZoom: _initialZoom,
            minZoom: _minZoom,
            maxZoom: _maxZoom,
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'id.teliseng.tel_iseng',
            ),
            if (_selectedFilter == EvacuationFilter.route)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: _officialRoute,
                    strokeWidth: 4.5,
                    color: AppColors.primaryBlue,
                  ),
                ],
              ),
            if (_selectedFilter == EvacuationFilter.safeDistance)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: _merapiPeak,
                    radius: 7000,
                    useRadiusInMeter: true,
                    color: AppColors.iconRed.withValues(alpha: 0.14),
                    borderColor: AppColors.iconRed.withValues(alpha: 0.55),
                    borderStrokeWidth: 2,
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                if (_selectedFilter == EvacuationFilter.safeDistance)
                  Marker(
                    point: _userPosition,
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
                else
                  Marker(
                    point: _shelterPoint,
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
              style: TextStyle(
                fontSize: 10,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ),
        Positioned(
          top: topPadding + 66,
          right: 16,
          child: MapControls(
            onZoomIn: () => _zoomBy(1),
            onZoomOut: () => _zoomBy(-1),
            onLayersPressed: () => setState(() {
              _selectedFilter = _selectedFilter == EvacuationFilter.shelter
                  ? EvacuationFilter.route
                  : EvacuationFilter.shelter;
            }),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 16,
          child: _selectedFilter == EvacuationFilter.safeDistance
              ? _SafeDistanceGpsCard(
                  distanceKm: _distanceFromHazardKm,
                  safeRadiusKm: _safeRadiusKm,
                  userPosition: _userPosition,
                  onStartNavigation: _startNavigation,
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _EvacuationMetricsCard(),
                    const SizedBox(height: 10),
                    _EvacuationRouteCard(
                      title: _selectedFilter == EvacuationFilter.shelter
                          ? AppStrings.evacuationShelterCardTitle
                          : AppStrings.evacuationCardTitle,
                      onStartNavigation: _startNavigation,
                    ),
                  ],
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
      borderRadius: BorderRadius.circular(22),
      elevation: 3,
      shadowColor: AppColors.shadow,
      child: InkWell(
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
  const _EvacuationMetricsCard();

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
      child: const IntrinsicHeight(
        child: Row(
          children: [
            Expanded(
              child: _EvacMetricSlot(
                icon: Icons.access_time,
                iconColor: Color(0xFFD97706),
                circleColor: Color(0xFFFFF4E6),
                value: AppStrings.evacuationMetricTimeValue,
                label: AppStrings.evacuationMetricTimeLabel,
              ),
            ),
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppColors.divider,
            ),
            Expanded(
              child: _EvacMetricSlot(
                icon: Icons.route_outlined,
                iconColor: Color(0xFFE11D48),
                circleColor: Color(0xFFFFF1F2),
                value: AppStrings.evacuationMetricDistanceValue,
                label: AppStrings.evacuationMetricDistanceLabel,
              ),
            ),
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppColors.divider,
            ),
            Expanded(
              child: _EvacMetricSlot(
                icon: Icons.shield_outlined,
                iconColor: Color(0xFF16A34A),
                circleColor: Color(0xFFECFDF5),
                value: AppStrings.evacuationMetricCapacityValue,
                label: AppStrings.evacuationMetricCapacityLabel,
              ),
            ),
          ],
        ),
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
          decoration: BoxDecoration(
            color: circleColor,
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 18,
            color: iconColor,
          ),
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
    required this.onStartNavigation,
  });

  final String title;
  final VoidCallback onStartNavigation;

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
          const _RouteInfoRow(
            icon: Icons.location_on_outlined,
            iconColor: Color(0xFFF59E0B),
            text: AppStrings.evacuationShelterAddress,
          ),
          const SizedBox(height: 8),
          const _RouteInfoRow(
            icon: Icons.check_circle,
            iconColor: Color(0xFF22C55E),
            text: AppStrings.evacuationRouteNote,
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
    required this.distanceKm,
    required this.safeRadiusKm,
    required this.userPosition,
    required this.onStartNavigation,
  });

  final double distanceKm;
  final double safeRadiusKm;
  final LatLng userPosition;
  final VoidCallback onStartNavigation;

  @override
  Widget build(BuildContext context) {
    final isSafe = distanceKm >= safeRadiusKm;
    final badgeBg =
        isSafe ? const Color(0xFFDCFCE7) : const Color(0xFFFEE2E2);
    final badgeFg =
        isSafe ? const Color(0xFF16A34A) : const Color(0xFFDC2626);

    final lat = userPosition.latitude.abs().toStringAsFixed(4);
    final lng = userPosition.longitude.abs().toStringAsFixed(4);
    final latDir = userPosition.latitude < 0 ? 'LS' : 'LU';
    final lngDir = userPosition.longitude >= 0 ? 'BT' : 'BB';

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
              const Text(
                AppStrings.safeDistanceTitle,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              Icon(
                isSafe ? Icons.verified_user : Icons.warning_amber_rounded,
                size: 20,
                color: badgeFg,
              ),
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
              isSafe
                  ? AppStrings.safeDistanceOutsideStatus
                  : AppStrings.safeDistanceInsideStatus,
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
                '${distanceKm.toStringAsFixed(1)} km',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'dari puncak',
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            AppStrings.safeDistanceLimitLabel,
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'GPS: $lat° $latDir, $lng° $lngDir',
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textMuted,
            ),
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
          if (!isSafe) ...[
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
                icon: const Icon(
                  Icons.near_me,
                  size: 17,
                  color: Colors.white,
                ),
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
