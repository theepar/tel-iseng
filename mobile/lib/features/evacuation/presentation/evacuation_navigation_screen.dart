import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../../shared/widgets/basemap_layer.dart';

import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/models/models.dart';
import '../../../core/motion/motion.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../shared/widgets/device_location_layer.dart';
import '../../../shared/widgets/map_compass.dart';
import '../../hazard/models/hazard_summary.dart';
import '../data/evac_tracker.dart';
import '../data/nav_session.dart';
import 'evac_trip_card.dart';

String _meters(double m) =>
    m < 1000 ? '${(m / 10).round() * 10} m' : formatKm(m / 1000);

String _duration(int seconds) {
  final minutes = (seconds / 60).ceil();
  return minutes < 60
      ? '$minutes mnt'
      : '${minutes ~/ 60} j ${minutes % 60} mnt';
}

IconData _stepIcon(String kind) => switch (kind) {
  'left' => Icons.turn_left,
  'right' => Icons.turn_right,
  'slight_left' => Icons.turn_slight_left,
  'slight_right' => Icons.turn_slight_right,
  'sharp_left' => Icons.turn_sharp_left,
  'sharp_right' => Icons.turn_sharp_right,
  'uturn' => Icons.u_turn_left,
  'roundabout' => Icons.roundabout_right,
  'merge' => Icons.merge,
  'ferry' => Icons.directions_boat,
  'depart' => Icons.navigation,
  'arrive' => Icons.flag,
  _ => Icons.straight,
};

NavRoute _routeFor(HazardSummary? hazard) {
  final option = hazard?.routeOption;
  if (option != null && option.points.length >= 2) {
    return NavRoute.fromOption(option);
  }
  return NavRoute(
    points: hazard?.officialRoute ?? const [],
    name: hazard?.shelterAddress ?? '',
  );
}

Future<NavRoute?> _fetchRoute(NavRoute current, LatLng from) async {
  final target = current.target;
  if (target != null) {
    final direct = await AppData.instance.routes.routeTo(
      from,
      target,
      name: current.name,
      mode: current.mode,
    );
    return direct.options.isEmpty
        ? null
        : NavRoute.fromOption(
            direct.options.first,
            mode: current.mode,
            target: target,
          );
  }
  final advice = await AppData.instance.routes.advice(
    from,
    mode: current.mode,
    limit: 5,
  );
  for (final option in [...advice.options, ?advice.suggestPosko]) {
    if (option.destination.id == current.destId) {
      return NavRoute.fromOption(option, mode: current.mode);
    }
  }
  return null;
}

class EvacuationNavigationScreen extends StatefulWidget {
  const EvacuationNavigationScreen({
    super.key,
    this.hazard,
    this.route,
    this.trackOnOpen = false,
  });

  static const routeName = '/evacuation/navigation';
  static bool get showing => _EvacuationNavigationScreenState._visible;

  final HazardSummary? hazard;
  final NavRoute? route;
  final bool trackOnOpen;

  @override
  State<EvacuationNavigationScreen> createState() =>
      _EvacuationNavigationScreenState();
}

class _EvacuationNavigationScreenState
    extends State<EvacuationNavigationScreen> {
  static const _pipChannel = MethodChannel('tel_iseng/navigation_pip');
  static _EvacuationNavigationScreenState? _pipOwner;
  static bool get _visible {
    final screen = _pipOwner;
    return screen != null &&
        screen.mounted &&
        (screen._expandedMap ||
            ModalRoute.of(screen.context)?.isCurrent == true);
  }

  final _tracker = EvacTracker.instance;
  late final NavRoute _initialRoute = widget.route ?? _routeFor(widget.hazard);
  late final NavSession _session = NavSession(
    route: _initialRoute,
    source: Listenable.merge([AppData.instance, _tracker]),
    position: () => _matchingTrip?.position ?? AppData.instance.gpsPosition,
    tripRoute: () {
      final trip = _matchingTrip;
      final option = _tracker.route;
      return trip == null || option == null
          ? null
          : NavRoute.fromOption(option, mode: trip.mode);
    },
    reroute: _fetchRoute,
  );
  final GlobalKey<_NavMapState> _map = GlobalKey<_NavMapState>();
  final _inPip = ValueNotifier(false);
  bool _mapReady = false;
  bool _stageChecked = false;
  bool _pipSupported = false;
  bool? _pipEnabled;
  bool _expandedMap = false;
  bool _ending = false;
  EvacCapabilities? _caps;
  Animation<double>? _routeAnimation;

  EvacTripState? get _matchingTrip {
    final trip = _tracker.trip;
    final option = _initialRoute.option;
    return trip != null &&
            option != null &&
            trip.destId == option.destination.id &&
            trip.destPoint == option.destination.point
        ? trip
        : null;
  }

  bool get _live => _matchingTrip?.arrived == false;

  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (_android) {
      _pipOwner = this;
      _pipChannel.setMethodCallHandler((call) async {
        if (call.method == 'modeChanged' && mounted)
          _inPip.value = call.arguments == true;
      });
      _tracker.addListener(_syncPip);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncPip();
      unawaited(_loadCapabilities());
      if (widget.trackOnOpen) unawaited(_startTracking());
    });
  }

  Future<void> _loadCapabilities() async {
    final caps = await _tracker.capabilities();
    if (mounted && caps != null) setState(() => _caps = caps);
  }

  Future<void> _startTracking() async {
    final option = _initialRoute.option;
    final point = AppData.instance.gpsPosition;
    if (!_tracker.supported || option == null || point == null || _live) return;
    final previous = _tracker.active ? _tracker.trip : null;
    if (previous != null) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text(AppStrings.tripReplaceTitle),
          content: Text(previous.destName),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text(AppStrings.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text(AppStrings.tripReplace),
            ),
          ],
        ),
      );
      if (!mounted || replace != true) {
        if (mounted) Navigator.of(context).pop();
        return;
      }
    }
    await AppData.instance.notifications.requestPermission();
    if (!mounted) return;
    final result = await _tracker.start(
      option: option,
      from: point,
      mode: _initialRoute.mode,
    );
    if (!mounted) return;
    if (result == EvacStartResult.ok) {
      unawaited(_loadCapabilities());
      return;
    }
    final message = result == EvacStartResult.noLocationPermission
        ? AppStrings.tripNeedLocation
        : AppStrings.tripStartFailed;
    if (result != EvacStartResult.unsupported) {
      ScaffoldMessenger.of(context)
          .showNotice(SnackBar(content: Text(message)));
    }
  }

  void _syncPip() {
    if (!_android || _pipOwner != this || !mounted) return;
    final enabled =
        _live &&
        _session.hasPath &&
        (_expandedMap || ModalRoute.of(context)?.isCurrent == true);
    if (enabled == _pipEnabled) return;
    _pipEnabled = enabled;
    unawaited(_configurePip(enabled));
  }

  Future<void> _configurePip(bool enabled) async {
    try {
      final flags = await _pipChannel.invokeMapMethod<String, bool>(
        'configure',
        {'enabled': enabled},
      );
      if (!mounted || _pipEnabled != enabled || _pipOwner != this) return;
      _inPip.value = flags?['inPip'] == true;
      setState(() => _pipSupported = flags?['supported'] == true);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> _enterPip() async {
    var entered = false;
    try {
      entered = await _pipChannel.invokeMethod<bool>('enter') == true;
    } on PlatformException {
      entered = false;
    } on MissingPluginException {
      entered = false;
    }
    if (!entered && mounted)
      ScaffoldMessenger.of(context).showNotice(
        const SnackBar(content: Text(AppStrings.tripPipUnavailable)),
      );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stageChecked)
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncPip());
    if (_stageChecked) return;
    _stageChecked = true;
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null ||
        animation.status == AnimationStatus.completed ||
        !Motion.instance.enabled) {
      _mapReady = true;
      return;
    }
    _routeAnimation = animation;
    animation.addStatusListener(_onRouteStatus);
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _routeAnimation = null;
    if (mounted) setState(() => _mapReady = true);
  }

  @override
  void dispose() {
    _tracker.removeListener(_syncPip);
    if (_pipOwner == this) {
      _pipOwner = null;
      _pipChannel.setMethodCallHandler(null);
      unawaited(_configurePip(false));
    }
    _inPip.dispose();
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _session.dispose();
    super.dispose();
  }

  Future<void> _markSafeAtShelter() async {
    if (_live && !await _tracker.stop()) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showNotice(
      const SnackBar(
        content: Text(AppStrings.activeNavMarkedSafeMsg),
        duration: Duration(seconds: 2),
      ),
    );
    Navigator.of(context).pop();
  }

  Future<void> _endNavigation() async {
    if (_ending) return;
    _ending = true;
    final end = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(AppStrings.tripEndTitle),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text(AppStrings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(AppStrings.tripEnd),
          ),
        ],
      ),
    );
    try {
      if (!mounted || end != true) return;
      if (_live && !await _tracker.stop()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showNotice(
            const SnackBar(content: Text(AppStrings.tripStopFailed)),
          );
        }
        return;
      }
      if (mounted) Navigator.of(context).pop();
    } finally {
      _ending = false;
    }
  }

  Future<void> _openExpandedMap() async {
    _expandedMap = true;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ValueListenableBuilder(
          valueListenable: _inPip,
          builder: (context, mini, _) => mini
              ? _buildMini()
              : Scaffold(
                  body: _NavMap(
                    session: _session,
                    expanded: true,
                    topInset: MediaQuery.paddingOf(context).top,
                    onResize: () => Navigator.of(context).pop(),
                  ),
                ),
        ),
      ),
    );
    _expandedMap = false;
    _syncPip();
  }

  Widget _buildMini() => Scaffold(
    backgroundColor: AppColors.surfaceWhite,
    body: ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
        final next = _session.nextStep;
        final step = next < 0 ? null : _session.route.steps[next];
        final distance = step == null
            ? _session.remainingM
            : _session.toNextStepM;
        final trip = _matchingTrip;
        final (icon, instruction) = !_live
            ? (Icons.flag, AppStrings.tripEnded)
            : trip?.gpsOn == false || _session.at == null
            ? (Icons.gps_not_fixed, AppStrings.activeNavWaitingGps)
            : trip?.rerouting == true || _session.rerouting
            ? (Icons.sync, AppStrings.tripRerouting)
            : _session.offRoute
            ? (Icons.wrong_location, AppStrings.activeNavOffRoute)
            : (
                _stepIcon(step?.kind ?? ''),
                '${_meters(distance)} · ${step?.instruction ?? AppStrings.activeNavShowRoute}',
              );
        return Column(
          children: [
            Expanded(
              child: _NavMap(
                session: _session,
                expanded: false,
                compact: true,
                onResize: () {},
              ),
            ),
            Container(
              height: 30,
              color: const Color(0xFF0A1628),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Icon(icon, color: Colors.white, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      instruction,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _inPip,
    builder: (context, mini, _) =>
        mini && !_expandedMap ? _buildMini() : _buildFull(context),
  );

  Widget _buildFull(BuildContext context) {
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
        actions: [
          if (_pipSupported && _pipEnabled == true)
            IconButton(
              icon: const Icon(Icons.picture_in_picture_alt_outlined),
              tooltip: AppStrings.tripPip,
              onPressed: _enterPip,
            ),
          IconButton(
            icon: const Icon(Icons.stop_circle_outlined),
            tooltip: AppStrings.tripEnd,
            onPressed: _endNavigation,
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: AppColors.divider),
        ),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          28 + MediaQuery.paddingOf(context).bottom,
        ),
        child: ListenableBuilder(
          listenable: _session,
          builder: (context, _) {
            final route = _session.route;
            final steps = route.steps;
            final next = _session.nextStep;
            final destination =
                widget.hazard?.shelterAddress ??
                (route.name.isEmpty
                    ? AppStrings.activeNavDestUnknown
                    : route.name);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: Reveal.list([
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: SizedBox(
                    height: 340,
                    child: _mapReady
                        ? _NavMap(
                            key: _map,
                            session: _session,
                            expanded: false,
                            onResize: _openExpandedMap,
                          )
                        : const ColoredBox(color: Color(0xFFE5E9F0)),
                  ),
                ),
                const SizedBox(height: 14),
                _DestinationActionCard(
                  destination: destination,
                  note: widget.hazard?.routeNote ?? '',
                  remainingTime: _session.hasPath
                      ? _duration(_session.remainingSeconds)
                      : '-',
                  remainingDistance: _session.hasPath
                      ? _meters(_session.remainingM)
                      : '-',
                  liveTrip: _matchingTrip,
                  needsPromotedHint: _caps?.needsPromotedHint == true,
                  onEnablePromoted: () async {
                    await _tracker.openSettings(page: 'promoted');
                    unawaited(_loadCapabilities());
                  },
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
                if (steps.isEmpty)
                  Text(
                    _session.hasPath
                        ? AppStrings.activeNavNoTurns
                        : AppStrings.activeNavNoRoute,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                for (var i = 0; i < steps.length; i++) ...[
                  _RouteStepTile(
                    step: steps[i],
                    isActive: i == next,
                    isPassed: i < next,
                    onTap: () => _map.currentState?.show(_session.stepPoint(i)),
                  ),
                  const SizedBox(height: 8),
                ],
              ]),
            );
          },
        ),
      ),
    );
  }
}

class _InstructionBanner extends StatelessWidget {
  const _InstructionBanner({required this.session});

  final NavSession session;

  @override
  Widget build(BuildContext context) {
    final next = session.nextStep;
    final step = next < 0 ? null : session.route.steps[next];
    final (icon, top, title, subtitle) = !session.hasPath
        ? (Icons.info_outline, '', AppStrings.activeNavNoRoute, '')
        : session.rerouting
        ? (Icons.sync, '', AppStrings.tripRerouting, '')
        : session.at == null
        ? (Icons.gps_not_fixed, '', AppStrings.activeNavWaitingGps, '')
        : session.offRoute
        ? (Icons.wrong_location, '', AppStrings.activeNavOffRoute, '')
        : session.arrived
        ? (Icons.flag, '', AppStrings.activeNavArrived, '')
        : step == null
        ? (
            Icons.straight,
            '${_meters(session.remainingM)} ${AppStrings.activeNavAhead}',
            AppStrings.activeNavNoTurns,
            '',
          )
        : (
            _stepIcon(step.kind),
            '${_meters(session.toNextStepM)} ${AppStrings.activeNavAhead}',
            step.instruction,
            step.street,
          );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1628),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: AppColors.primaryBlue,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: Colors.white, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (top.isNotEmpty)
                  Text(
                    top,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryBlue,
                    ),
                  ),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: Colors.white,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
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

class _NavMap extends StatefulWidget {
  const _NavMap({
    super.key,
    required this.session,
    required this.expanded,
    required this.onResize,
    this.topInset = 0,
    this.compact = false,
  });

  final NavSession session;
  final bool expanded;
  final VoidCallback onResize;
  final double topInset;
  final bool compact;

  @override
  State<_NavMap> createState() => _NavMapState();
}

class _NavMapState extends State<_NavMap> with SingleTickerProviderStateMixin {
  static const double _minZoom = 4.0;
  static const double _maxZoom = 18.0;
  static const double _followZoom = 16.5;

  final MapController _controller = MapController();
  late final _camera = MapCameraAnimator(_controller, this);
  bool _follow = true;
  LatLng? _followed;
  List<LatLng>? _routePoints;
  List<Widget> _routeLayers = const [];

  @override
  void initState() {
    super.initState();
    _followed = widget.session.at;
    widget.session.addListener(_onSession);
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSession);
    _camera.dispose();
    super.dispose();
  }

  void _onSession() {
    if (!mounted) return;
    final at = widget.session.at;
    if (_follow && at != null && at != _followed) {
      _followed = at;
      _camera.moveTo(at, _followZoom);
    }
    setState(() {});
  }

  void show(LatLng point) {
    _follow = false;
    _camera.moveTo(point, _followZoom);
  }

  void _recenter() {
    _follow = true;
    final at = widget.session.at;
    if (at != null) _camera.moveTo(at, _followZoom);
  }

  void _zoomBy(double delta) =>
      _camera.zoomBy(delta, min: _minZoom, max: _maxZoom);

  List<Widget> _routeLayersFor(List<LatLng> points) {
    if (!identical(points, _routePoints)) {
      _routePoints = points;
      _routeLayers = points.length >= 2
          ? [
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: points,
                    strokeWidth: 5,
                    color: AppColors.primaryBlue,
                  ),
                ],
              ),
              MarkerLayer(
                rotate: true,
                markers: [
                  Marker(
                    point: points.last,
                    width: 26,
                    height: 26,
                    child: const Icon(Icons.flag, color: AppColors.iconRed),
                  ),
                ],
              ),
            ]
          : const [];
    }
    return _routeLayers;
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final points = session.route.points;
    return Stack(
      children: [
        FlutterMap(
          mapController: _controller,
          options: MapOptions(
            interactionOptions: widget.compact
                ? const InteractionOptions(flags: InteractiveFlag.none)
                : MapCompass.interactionsFor(context),
            initialCenter:
                (widget.compact ? session.at : null) ??
                points.firstOrNull ??
                AppData.instance.userPosition,
            initialZoom: widget.compact ? _followZoom : 14,
            initialCameraFit: points.length < 2 || widget.compact
                ? null
                : CameraFit.coordinates(
                    coordinates: points,
                    padding: const EdgeInsets.fromLTRB(36, 110, 80, 36),
                    maxZoom: 17,
                  ),
            minZoom: _minZoom,
            maxZoom: _maxZoom,
            onPositionChanged: (_, byGesture) {
              if (byGesture) _follow = false;
            },
          ),
          children: [
            const BasemapLayer(),
            ..._routeLayersFor(points),
            const DeviceLocationLayer(),
          ],
        ),
        if (!widget.compact)
          Positioned(
            top: widget.topInset + 10,
            left: 10,
            right: 10,
            child: _InstructionBanner(session: session),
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
            child: BasemapAttribution(
              style: TextStyle(
                fontSize: widget.compact ? 7 : 12,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ),
        if (!widget.compact)
          Positioned(
            bottom: 10,
            right: 10,
            child: Column(
              children: [
                MapCompass(mapController: _controller),
                const SizedBox(height: 6),
                _MiniZoomButton(
                  icon: Icons.my_location,
                  semanticLabel: AppStrings.activeNavRecenter,
                  onPressed: _recenter,
                ),
                const SizedBox(height: 6),
                _MiniZoomButton(
                  icon: Icons.add,
                  semanticLabel: AppStrings.zoomInLabel,
                  onPressed: () => _zoomBy(1),
                ),
                const SizedBox(height: 6),
                _MiniZoomButton(
                  icon: Icons.remove,
                  semanticLabel: AppStrings.zoomOutLabel,
                  onPressed: () => _zoomBy(-1),
                ),
                const SizedBox(height: 6),
                _MiniZoomButton(
                  icon: widget.expanded
                      ? Icons.close_fullscreen_rounded
                      : Icons.open_in_full_rounded,
                  semanticLabel: widget.expanded
                      ? AppStrings.activeNavCollapseMap
                      : AppStrings.activeNavExpandMap,
                  onPressed: widget.onResize,
                ),
              ],
            ),
          ),
      ],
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
        child: PressableInkWell(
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
    required this.destination,
    required this.note,
    required this.remainingTime,
    required this.remainingDistance,
    required this.onMarkSafe,
    this.liveTrip,
    this.needsPromotedHint = false,
    this.onEnablePromoted,
  });

  final String destination;
  final String note;
  final String remainingTime;
  final String remainingDistance;
  final VoidCallback onMarkSafe;
  final EvacTripState? liveTrip;
  final bool needsPromotedHint;
  final VoidCallback? onEnablePromoted;

  @override
  Widget build(BuildContext context) {
    final trip = liveTrip;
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      destination,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      note,
                      style: const TextStyle(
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
                      fontSize: 12,
                      height: 1.25,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (trip != null && !trip.arrived) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F7FF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.sensors,
                        size: 16,
                        color: AppColors.primaryBlue,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Live Track · ${evacStageLabel(trip.stage)}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryBlue,
                          ),
                        ),
                      ),
                      if (needsPromotedHint && onEnablePromoted != null)
                        InkWell(
                          onTap: onEnablePromoted,
                          borderRadius: BorderRadius.circular(8),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Text(
                              'Layar kunci',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryBlue,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: MotionProgressBar(
                      value: trip.hasFix ? trip.progress : null,
                      minHeight: 6,
                      backgroundColor: const Color(0xFFDBEAFE),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppColors.primaryBlue,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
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
    required this.isPassed,
    required this.onTap,
  });

  final RouteStep step;
  final bool isActive;
  final bool isPassed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final detail = [
      if (step.street.isNotEmpty) step.street,
      if (step.distanceM > 0) _meters(step.distanceM.toDouble()),
    ].join(' · ');
    return Opacity(
      opacity: isPassed ? 0.45 : 1,
      child: Material(
        color: isActive ? const Color(0xFFD6EEFF) : AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(16),
        child: PressableInkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isActive ? const Color(0xFF60A5FA) : AppColors.divider,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  _stepIcon(step.kind),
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
                      if (detail.isNotEmpty)
                        Text(
                          detail,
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
      ),
    );
  }
}
