import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/models/models.dart';

class NavRoute {
  const NavRoute({
    required this.points,
    this.steps = const [],
    this.destId = '',
    this.name = '',
    this.durationS = 0,
    this.mode = 'auto',
    this.target,
    this.option,
  });

  factory NavRoute.fromOption(
    RouteOption option, {
    String mode = 'auto',
    LatLng? target,
  }) => NavRoute(
    points: option.points,
    steps: option.steps,
    destId: option.destination.id,
    name: option.destination.name,
    durationS: option.durationS,
    mode: mode,
    target:
        target ??
        (option.destination.type == 'target' ? option.destination.point : null),
    option: option,
  );

  final List<LatLng> points;
  final List<RouteStep> steps;
  final String destId;
  final String name;
  final int durationS;
  final String mode;
  final LatLng? target;
  final RouteOption? option;
}

List<double> cumulativeMeters(List<LatLng> points) {
  const distance = Distance();
  final out = <double>[if (points.isNotEmpty) 0];
  for (var i = 1; i < points.length; i++) {
    out.add(out.last + distance.as(LengthUnit.Meter, points[i - 1], points[i]));
  }
  return out;
}

({double alongM, double offM}) locateOnRoute(
  List<LatLng> points,
  List<double> cumulative,
  LatLng at,
) {
  const metersPerDegree = 111320.0;
  final scale = cos(at.latitude * pi / 180);
  (double, double) flat(LatLng p) => (
    (p.longitude - at.longitude) * metersPerDegree * scale,
    (p.latitude - at.latitude) * metersPerDegree,
  );
  var bestOff = double.infinity;
  var bestAlong = 0.0;
  for (var i = 1; i < points.length; i++) {
    final (ax, ay) = flat(points[i - 1]);
    final (bx, by) = flat(points[i]);
    final dx = bx - ax, dy = by - ay;
    final length = dx * dx + dy * dy;
    final t = length == 0
        ? 0.0
        : (-(ax * dx + ay * dy) / length).clamp(0.0, 1.0);
    final x = ax + dx * t, y = ay + dy * t;
    final off = sqrt(x * x + y * y);
    if (off < bestOff) {
      bestOff = off;
      bestAlong = cumulative[i - 1] + (cumulative[i] - cumulative[i - 1]) * t;
    }
  }
  return (alongM: bestAlong, offM: bestOff);
}

class NavSession extends ChangeNotifier {
  NavSession({
    required NavRoute route,
    required this.source,
    required this.position,
    this.tripRoute,
    this.reroute,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _use(route);
    source.addListener(_update);
    _update();
  }

  static const double offRouteLimitM = 60;
  static const double arriveLimitM = 30;
  static const Duration rerouteCooldown = Duration(seconds: 60);

  final Listenable source;
  final LatLng? Function() position;
  final NavRoute? Function()? tripRoute;
  final Future<NavRoute?> Function(NavRoute current, LatLng from)? reroute;
  final DateTime Function() _clock;

  late NavRoute _route;
  List<double> _cumulative = const [];
  LatLng? _at;
  double _alongM = 0;
  double _offM = 0;
  bool _rerouting = false;
  bool _disposed = false;
  DateTime? _lastReroute;

  NavRoute get route => _route;
  LatLng? get at => _at;
  bool get rerouting => _rerouting && _currentTripRoute() == null;
  bool get hasPath => _route.points.length >= 2;
  bool get offRoute => _at != null && hasPath && _offM > offRouteLimitM;
  double get totalM => _cumulative.isEmpty ? 0 : _cumulative.last;
  double get remainingM => totalM - _alongM;
  bool get arrived =>
      _at != null && hasPath && !offRoute && remainingM <= arriveLimitM;

  int get remainingSeconds {
    if (_route.durationS > 0 && totalM > 0) {
      return (_route.durationS * remainingM / totalM).round();
    }
    return (remainingM / 1.25).round();
  }

  int get nextStep {
    final steps = _route.steps;
    if (steps.isEmpty) return -1;
    for (var i = 0; i < steps.length; i++) {
      if (stepStartM(i) > _alongM + 10) return i;
    }
    return steps.length - 1;
  }

  double stepStartM(int i) => _cumulative.isEmpty
      ? 0
      : _cumulative[_route.steps[i].index.clamp(0, _cumulative.length - 1)];

  double get toNextStepM =>
      nextStep < 0 ? remainingM : max(0, stepStartM(nextStep) - _alongM);

  LatLng stepPoint(int i) =>
      _route.points[_route.steps[i].index.clamp(0, _route.points.length - 1)];

  void _use(NavRoute route) {
    _route = route;
    _cumulative = cumulativeMeters(route.points);
    _alongM = 0;
    _offM = 0;
  }

  void _locate(LatLng at) {
    if (!hasPath) return;
    final found = locateOnRoute(_route.points, _cumulative, at);
    _alongM = found.alongM;
    _offM = found.offM;
  }

  NavRoute? _currentTripRoute() {
    final trip = tripRoute?.call();
    return trip != null && trip.destId == _route.destId ? trip : null;
  }

  void _update() {
    final trip = _currentTripRoute();
    if (trip != null &&
        (!identical(trip.option, _route.option) ||
            !listEquals(trip.points, _route.points))) {
      _use(trip);
    }
    final at = _at = position();
    if (at != null) _locate(at);
    notifyListeners();
    if (at != null && trip == null && (offRoute || _route.steps.isEmpty)) {
      unawaited(_reroute(at));
    }
  }

  Future<void> _reroute(LatLng from) async {
    final fn = reroute;
    if (fn == null || _rerouting || _route.destId.isEmpty) return;
    final now = _clock();
    final last = _lastReroute;
    if (last != null && now.difference(last) < rerouteCooldown) return;
    _lastReroute = now;
    _rerouting = true;
    notifyListeners();
    final current = _route;
    try {
      final next = await fn(current, from);
      if (_disposed ||
          !identical(current, _route) ||
          _currentTripRoute() != null) {
        return;
      }
      if (next != null && next.points.length >= 2) {
        _use(next);
        _locate(_at ?? from);
      }
    } catch (e) {
      debugPrint('navigation reroute failed: ${e.runtimeType}');
    } finally {
      _rerouting = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    source.removeListener(_update);
    super.dispose();
  }
}
