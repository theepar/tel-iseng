import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../data/services/family_service.dart';
import '../l10n/app_strings.dart';
import '../models/hazard_summary.dart';
import '../theme/app_theme.dart';

class _NavStep {
  const _NavStep({
    required this.instruction,
    required this.street,
    required this.distanceLabel,
    required this.durationLabel,
    required this.remainingTime,
    required this.remainingDistance,
    required this.point,
  });

  final String instruction;
  final String street;
  final String distanceLabel;
  final String durationLabel;
  final String remainingTime;
  final String remainingDistance;
  final LatLng point;
}

class EvacuationNavigationScreen extends StatefulWidget {
  const EvacuationNavigationScreen({super.key, this.hazard});

  final HazardSummary? hazard;

  @override
  State<EvacuationNavigationScreen> createState() =>
      _EvacuationNavigationScreenState();
}

class _EvacuationNavigationScreenState
    extends State<EvacuationNavigationScreen> {
  late final TileProvider _tileProvider = AppData.instance.tileProvider();

  final MapController _mapController = MapController();
  int _activeStepIndex = 0;

  static const double _minZoom = 4.0;
  static const double _maxZoom = 18.0;

  late final List<_NavStep> _steps = _buildSteps();

  List<_NavStep> _buildSteps() {
    final data = AppData.instance;
    if (!data.isLive) return _demoSteps;
    final hazard = widget.hazard;
    final user = data.userPosition;
    final route = hazard?.officialRoute ?? const <LatLng>[];
    final shelter = hazard?.shelterPoint ?? (route.isEmpty ? null : route.last);
    if (shelter == null) {
      return [
        _NavStep(
          instruction: 'Belum ada titik aman di data wilayah',
          street: hazard?.routeNote ?? 'Ikuti arahan petugas setempat',
          distanceLabel: '-',
          durationLabel: '-',
          remainingTime: '-',
          remainingDistance: '-',
          point: user,
        ),
      ];
    }
    final path = [
      user,
      ...(route.length >= 2 ? route : [shelter]),
    ];
    const distance = Distance();
    final cumulative = <double>[0];
    for (var i = 1; i < path.length; i++) {
      cumulative.add(
        cumulative.last + distance.as(LengthUnit.Meter, path[i - 1], path[i]),
      );
    }
    final total = cumulative.last;
    final picks = <int>{
      1,
      if (path.length > 3) (path.length - 1) ~/ 3,
      if (path.length > 4) 2 * (path.length - 1) ~/ 3,
      path.length - 1,
    }.toList()..sort();
    String minutes(double m) =>
        '${(m / 1000 / 4.5 * 60).ceil().clamp(1, 1 << 20)} mnt';
    final steps = <_NavStep>[];
    var previous = 0.0;
    for (var k = 0; k < picks.length; k++) {
      final i = picks[k];
      final segment = cumulative[i] - previous;
      final remaining = total - previous;
      previous = cumulative[i];
      final last = k == picks.length - 1;
      steps.add(
        _NavStep(
          instruction: last
              ? 'Tiba di titik aman'
              : k == 0
              ? 'Menuju jalur evakuasi resmi'
              : 'Ikuti jalur evakuasi resmi',
          street: last
              ? (hazard?.shelterAddress ?? 'Titik aman')
              : (hazard?.routeNote ?? 'Jalur evakuasi'),
          distanceLabel: formatKm(segment / 1000),
          durationLabel: minutes(segment),
          remainingTime: minutes(remaining),
          remainingDistance: formatKm(remaining / 1000),
          point: path[i],
        ),
      );
    }
    return steps;
  }

  static const List<_NavStep> _demoSteps = [
    _NavStep(
      instruction: 'Menuju jalan arteri menghindari gang sempit',
      street: 'Jl. Raya Tajem',
      distanceLabel: '900 m',
      durationLabel: '3 mnt',
      remainingTime: '9 mnt',
      remainingDistance: '2.9 km',
      point: LatLng(-7.7495, 110.4285),
    ),
    _NavStep(
      instruction: 'Belok kanan ke jalur evakuasi selatan',
      street: 'Ring Road Timur',
      distanceLabel: '1.6 km',
      durationLabel: '4 mnt',
      remainingTime: '6 mnt',
      remainingDistance: '2.0 km',
      point: LatLng(-7.7620, 110.4310),
    ),
    _NavStep(
      instruction: 'Lurus ikuti jalur evakuasi utama',
      street: 'Jl. Stadion Maguwoharjo',
      distanceLabel: '300 m',
      durationLabel: '1 mnt',
      remainingTime: '2 mnt',
      remainingDistance: '400 m',
      point: LatLng(-7.7685, 110.4235),
    ),
    _NavStep(
      instruction: 'Masuk area terbuka Stadion Maguwoharjo',
      street: 'Gerbang Utama Posko',
      distanceLabel: '100 m',
      durationLabel: '1 mnt',
      remainingTime: '1 mnt',
      remainingDistance: '100 m',
      point: LatLng(-7.7695, 110.4210),
    ),
  ];

  void _zoomBy(double delta) {
    final camera = _mapController.camera;
    final nextZoom = (camera.zoom + delta).clamp(_minZoom, _maxZoom);
    _mapController.move(camera.center, nextZoom);
  }

  void _simulateNextStep() {
    final nextIndex = (_activeStepIndex + 1) % _steps.length;
    setState(() => _activeStepIndex = nextIndex);
    _mapController.move(_steps[nextIndex].point, 13.5);
  }

  void _markSafeAtShelter() {
    final data = AppData.instance;
    if (data.isLive) data.family.setMyStatus(MemberStatus.safe);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(AppStrings.activeNavMarkedSafeMsg),
        duration: Duration(seconds: 2),
      ),
    );
    Navigator.of(context).pop();
  }

  void _openExpandedMap() {
    final current = _steps[_activeStepIndex];
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullScreenRouteMap(
          stepNumber: _activeStepIndex + 1,
          totalSteps: _steps.length,
          step: current,
          routePoints: _steps.map((s) => s.point).toList(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _steps[_activeStepIndex];

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: const Text(
          AppStrings.activeNavTitle,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: AppColors.divider),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _EmbeddedRouteMap(
              mapController: _mapController,
              stepNumber: _activeStepIndex + 1,
              totalSteps: _steps.length,
              step: current,
              routePoints: _steps.map((s) => s.point).toList(),
              activePoint: current.point,
              tileProvider: _tileProvider,
              onZoomIn: () => _zoomBy(1),
              onZoomOut: () => _zoomBy(-1),
              onExpand: _openExpandedMap,
            ),
            const SizedBox(height: 14),
            _DestinationActionCard(
              remainingTime: current.remainingTime,
              remainingDistance: current.remainingDistance,
              onSimulateNext: _simulateNextStep,
              onMarkSafe: _markSafeAtShelter,
            ),
            const SizedBox(height: 18),
            const Text(
              AppStrings.activeNavAllStepsTitle,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < _steps.length; i++) ...[
              _RouteStepTile(
                step: _steps[i],
                isActive: i == _activeStepIndex,
                onTap: () {
                  setState(() => _activeStepIndex = i);
                  _mapController.move(_steps[i].point, 13.5);
                },
              ),
              if (i < _steps.length - 1) const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }
}

class _DarkInstructionBanner extends StatelessWidget {
  const _DarkInstructionBanner({
    required this.stepNumber,
    required this.totalSteps,
    required this.step,
  });

  final int stepNumber;
  final int totalSteps;
  final _NavStep step;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1628),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: AppColors.primaryBlue,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.turn_right_rounded,
              color: Colors.white,
              size: 26,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Langkah $stepNumber dari $totalSteps · '
                  '${step.distanceLabel} · ${step.durationLabel}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primaryBlue,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  step.instruction,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  step.street,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmbeddedRouteMap extends StatelessWidget {
  const _EmbeddedRouteMap({
    required this.mapController,
    required this.stepNumber,
    required this.totalSteps,
    required this.step,
    required this.routePoints,
    required this.activePoint,
    required this.tileProvider,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onExpand,
  });

  final TileProvider tileProvider;
  final MapController mapController;
  final int stepNumber;
  final int totalSteps;
  final _NavStep step;
  final List<LatLng> routePoints;
  final LatLng activePoint;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        height: 295,
        width: double.infinity,
        child: Stack(
          children: [
            FlutterMap(
              mapController: mapController,
              options: MapOptions(
                initialCenter: activePoint,
                initialZoom: 13.0,
                minZoom: 4.0,
                maxZoom: 18.0,
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'id.teliseng.tel_iseng',
                  tileProvider: tileProvider,
                ),
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: routePoints,
                      strokeWidth: 4.5,
                      color: AppColors.primaryBlue,
                    ),
                  ],
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: activePoint,
                      width: 22,
                      height: 22,
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.primaryBlue,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 3),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: _DarkInstructionBanner(
                stepNumber: stepNumber,
                totalSteps: totalSteps,
                step: step,
              ),
            ),
            Positioned(
              left: 10,
              bottom: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  AppStrings.osmAttribution,
                  style: TextStyle(
                    fontSize: 9.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 10,
              right: 10,
              child: Column(
                children: [
                  _MiniZoomButton(
                    icon: Icons.add,
                    semanticLabel: AppStrings.zoomInLabel,
                    onPressed: onZoomIn,
                  ),
                  const SizedBox(height: 6),
                  _MiniZoomButton(
                    icon: Icons.remove,
                    semanticLabel: AppStrings.zoomOutLabel,
                    onPressed: onZoomOut,
                  ),
                  const SizedBox(height: 6),
                  _MiniZoomButton(
                    icon: Icons.open_in_full_rounded,
                    semanticLabel: AppStrings.activeNavExpandMap,
                    onPressed: onExpand,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniZoomButton extends StatelessWidget {
  const _MiniZoomButton({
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
        elevation: 2,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 18, color: AppColors.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _DestinationActionCard extends StatelessWidget {
  const _DestinationActionCard({
    required this.remainingTime,
    required this.remainingDistance,
    required this.onSimulateNext,
    required this.onMarkSafe,
  });

  final String remainingTime;
  final String remainingDistance;
  final VoidCallback onSimulateNext;
  final VoidCallback onMarkSafe;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.activeNavDestName,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      AppStrings.activeNavDestDesc,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    remainingTime,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$remainingDistance\n${AppStrings.activeNavRemainingSuffix}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 11,
                      height: 1.25,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0A1628),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: onSimulateNext,
              icon: const Icon(
                Icons.skip_next_rounded,
                size: 20,
                color: Colors.white,
              ),
              label: const Text(
                AppStrings.activeNavSimulateNext,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primaryBlue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: onMarkSafe,
              icon: const Icon(
                Icons.check_circle,
                size: 18,
                color: Colors.white,
              ),
              label: const Text(
                AppStrings.activeNavMarkSafe,
                style: TextStyle(
                  fontSize: 13.5,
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

class _RouteStepTile extends StatelessWidget {
  const _RouteStepTile({
    required this.step,
    required this.isActive,
    required this.onTap,
  });

  final _NavStep step;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isActive ? const Color(0xFFD6EEFF) : AppColors.surfaceWhite,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isActive ? const Color(0xFF60A5FA) : AppColors.divider,
              width: isActive ? 1.2 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.turn_right_rounded,
                size: 22,
                color: isActive ? AppColors.primaryBlue : AppColors.textMuted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      step.instruction,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${step.street} · ${step.distanceLabel} · ${step.durationLabel}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FullScreenRouteMap extends StatefulWidget {
  const _FullScreenRouteMap({
    required this.stepNumber,
    required this.totalSteps,
    required this.step,
    required this.routePoints,
  });

  final int stepNumber;
  final int totalSteps;
  final _NavStep step;
  final List<LatLng> routePoints;

  @override
  State<_FullScreenRouteMap> createState() => _FullScreenRouteMapState();
}

class _FullScreenRouteMapState extends State<_FullScreenRouteMap> {
  late final TileProvider _tileProvider = AppData.instance.tileProvider();

  final MapController _mapController = MapController();

  void _zoomBy(double delta) {
    final camera = _mapController.camera;
    final nextZoom = (camera.zoom + delta).clamp(4.0, 18.0);
    _mapController.move(camera.center, nextZoom);
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: widget.step.point,
              initialZoom: 14.0,
              minZoom: 4.0,
              maxZoom: 18.0,
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'id.teliseng.tel_iseng',
                tileProvider: _tileProvider,
              ),
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: widget.routePoints,
                    strokeWidth: 5.0,
                    color: AppColors.primaryBlue,
                  ),
                ],
              ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: widget.step.point,
                    width: 24,
                    height: 24,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.primaryBlue,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            top: topPadding + 12,
            left: 16,
            right: 16,
            child: _DarkInstructionBanner(
              stepNumber: widget.stepNumber,
              totalSteps: widget.totalSteps,
              step: widget.step,
            ),
          ),
          Positioned(
            right: 16,
            bottom: bottomPadding + 24,
            child: Column(
              children: [
                _MiniZoomButton(
                  icon: Icons.add,
                  semanticLabel: AppStrings.zoomInLabel,
                  onPressed: () => _zoomBy(1),
                ),
                const SizedBox(height: 8),
                _MiniZoomButton(
                  icon: Icons.remove,
                  semanticLabel: AppStrings.zoomOutLabel,
                  onPressed: () => _zoomBy(-1),
                ),
                const SizedBox(height: 8),
                _MiniZoomButton(
                  icon: Icons.close_fullscreen_rounded,
                  semanticLabel: AppStrings.activeNavCollapseMap,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          Positioned(
            left: 16,
            bottom: bottomPadding + 24,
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
        ],
      ),
    );
  }
}
