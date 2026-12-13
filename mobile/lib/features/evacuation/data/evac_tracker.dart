import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/models/models.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/local_store.dart';
import '../../posko/data/forum_service.dart';

enum EvacStage { start, enRoute, half, near, arrived }

EvacStage evacStageFrom(Object? wire) => switch (wire) {
  'en_route' => EvacStage.enRoute,
  'half' => EvacStage.half,
  'near' => EvacStage.near,
  'arrived' => EvacStage.arrived,
  _ => EvacStage.start,
};

enum EvacStartResult {
  ok,
  noLocationPermission,
  notificationsDisabled,
  unsupported,
  failed,
}

class EvacCapabilities {
  const EvacCapabilities({
    required this.sdk,
    required this.progressStyle,
    required this.promotedAllowed,
    required this.notificationsEnabled,
  });

  final int sdk;
  final bool progressStyle;
  final bool promotedAllowed;
  final bool notificationsEnabled;

  bool get needsPromotedHint => progressStyle && !promotedAllowed;

  factory EvacCapabilities.fromMap(Map<Object?, Object?> m) => EvacCapabilities(
    sdk: (m['sdk'] as num?)?.toInt() ?? 0,
    progressStyle: m['progressStyle'] == true,
    promotedAllowed: m['promotedAllowed'] == true,
    notificationsEnabled: m['notificationsEnabled'] == true,
  );
}

class EvacLaunch {
  const EvacLaunch({
    required this.action,
    required this.forumId,
    required this.destName,
    required this.destId,
    required this.kind,
    this.point,
  });

  final String action;
  final String forumId;
  final String destName;
  final String destId;
  final String kind;
  final LatLng? point;

  factory EvacLaunch.fromMap(Map<Object?, Object?> m) {
    final lat = m['lat'];
    final lng = m['lng'];
    return EvacLaunch(
      action: '${m['action'] ?? ''}',
      forumId: '${m['forumId'] ?? ''}',
      destName: '${m['destName'] ?? ''}',
      destId: '${m['destId'] ?? ''}',
      kind: '${m['kind'] ?? ''}',
      point: lat is num && lng is num
          ? LatLng(lat.toDouble(), lng.toDouble())
          : null,
    );
  }
}

class EvacTripState {
  const EvacTripState({
    required this.tripId,
    required this.destId,
    required this.destName,
    required this.kind,
    required this.forumId,
    required this.destPoint,
    required this.mode,
    this.hasFix = false,
    this.gpsOn = true,
    this.remainingM = 0,
    this.totalM = 0,
    this.progress = 0,
    this.etaS = 0,
    this.stage = EvacStage.start,
    this.position,
    this.rerouting = false,
  });

  final String tripId;
  final String destId;
  final String destName;
  final String kind;
  final String forumId;
  final LatLng destPoint;
  final String mode;
  final bool hasFix;
  final bool gpsOn;
  final double remainingM;
  final double totalM;
  final double progress;
  final double etaS;
  final EvacStage stage;
  final LatLng? position;
  final bool rerouting;

  bool get arrived => stage == EvacStage.arrived;

  EvacTripState copyWith({
    bool? rerouting,
    EvacStage? stage,
    double? remainingM,
    double? progress,
    double? etaS,
    bool? hasFix,
  }) => EvacTripState(
    tripId: tripId,
    destId: destId,
    destName: destName,
    kind: kind,
    forumId: forumId,
    destPoint: destPoint,
    mode: mode,
    hasFix: hasFix ?? this.hasFix,
    gpsOn: gpsOn,
    remainingM: remainingM ?? this.remainingM,
    totalM: totalM,
    progress: progress ?? this.progress,
    etaS: etaS ?? this.etaS,
    stage: stage ?? this.stage,
    position: position,
    rerouting: rerouting ?? this.rerouting,
  );

  factory EvacTripState.fromMap(
    Map<Object?, Object?> m, {
    bool rerouting = false,
  }) {
    double d(Object? v) => v is num ? v.toDouble() : 0;
    final lat = m['lat'];
    final lng = m['lng'];
    return EvacTripState(
      tripId: '${m['tripId'] ?? ''}',
      destId: '${m['destId'] ?? ''}',
      destName: '${m['destName'] ?? ''}',
      kind: '${m['kind'] ?? ''}',
      forumId: '${m['forumId'] ?? ''}',
      destPoint: LatLng(d(m['destLat']), d(m['destLng'])),
      mode: '${m['mode'] ?? 'auto'}',
      hasFix: m['hasFix'] == true,
      gpsOn: m['gpsOn'] != false,
      remainingM: d(m['remainingM']),
      totalM: d(m['totalM']),
      progress: d(m['progress']).clamp(0.0, 1.0),
      etaS: d(m['etaS']),
      stage: evacStageFrom(m['stage']),
      position: lat is num && lng is num
          ? LatLng(lat.toDouble(), lng.toDouble())
          : null,
      rerouting: rerouting,
    );
  }
}

typedef EvacRerouter = Future<RouteAdvice> Function(LatLng from, String mode);

class EvacTracker extends ChangeNotifier {
  EvacTracker({MethodChannel? method, EventChannel? events, bool? supported})
    : _method = method ?? const MethodChannel('id.teliseng/evac'),
      _events = events ?? const EventChannel('id.teliseng/evac_events'),
      _supported =
          supported ??
          (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  static final EvacTracker instance = EvacTracker();

  static const Duration rerouteCooldown = Duration(seconds: 60);
  static const _savedRouteKey = 'evac.active_route';

  final MethodChannel _method;
  final EventChannel _events;
  final bool _supported;

  StreamSubscription<dynamic>? _sub;
  EvacTripState? _trip;
  RouteOption? _route;
  String _lastError = '';
  bool _rerouting = false;
  DateTime? _lastReroute;
  bool _initialized = false;
  LocalStore? _store;

  EvacRerouter? rerouter;
  Future<RouteAdvice> Function(LatLng from, EvacTripState trip)? directRerouter;
  void Function(EvacLaunch launch)? onLaunch;

  bool get supported => _supported;
  EvacTripState? get trip => _trip;
  RouteOption? get route =>
      _trip != null &&
          _route?.destination.id == _trip!.destId &&
          _route?.destination.point == _trip!.destPoint
      ? _route
      : null;
  bool get active => _trip != null && !_trip!.arrived;
  String get lastError => _lastError;

  void attachStore(LocalStore store) {
    _store = store;
    _restoreRoute();
    if (_trip != null) notifyListeners();
  }

  void _restoreRoute() {
    final trip = _trip;
    if (trip == null || route != null) return;
    final saved = _store?.getMap(_savedRouteKey);
    final option = saved?['option'];
    if (saved?['trip_id'] == trip.tripId && option is Map<String, dynamic>) {
      _route = RouteOption.fromJson(option);
    }
  }

  Future<void> _saveRoute() async {
    final trip = _trip;
    final option = route;
    if (trip == null || option == null) return;
    try {
      await _store?.setJson(_savedRouteKey, {
        'trip_id': trip.tripId,
        'option': option.toJson(),
      });
    } on Exception catch (error) {
      debugPrint('evac route save failed: $error');
    }
  }

  void _clearRoute() {
    _route = null;
    unawaited(_store?.remove(_savedRouteKey));
  }

  Future<void> init() async {
    if (!_supported || _initialized) return;
    _initialized = true;
    _sub = _events.receiveBroadcastStream().listen(
      _onEvent,
      onError: (Object e) => debugPrint('evac events: $e'),
    );
    try {
      final state = await _method.invokeMapMethod<Object?, Object?>('state');
      if (state != null && state['running'] == true) {
        _trip = EvacTripState.fromMap(state);
        _restoreRoute();
        notifyListeners();
      }
    } on PlatformException catch (e) {
      debugPrint('evac state: $e');
    } on MissingPluginException {
      return;
    }
    await _drainLaunch();
  }

  Future<void> _drainLaunch() async {
    try {
      final launch = await _method.invokeMapMethod<Object?, Object?>(
        'consumeLaunch',
      );
      if (launch != null) onLaunch?.call(EvacLaunch.fromMap(launch));
    } on PlatformException catch (e) {
      debugPrint('evac launch: $e');
    } on MissingPluginException {
      return;
    }
  }

  Future<EvacCapabilities?> capabilities() async {
    if (!_supported) return null;
    try {
      final m = await _method.invokeMapMethod<Object?, Object?>('capabilities');
      return m == null ? null : EvacCapabilities.fromMap(m);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<EvacStartResult> start({
    required RouteOption option,
    required LatLng from,
    required String mode,
  }) async {
    if (!_supported) return EvacStartResult.unsupported;
    final dest = option.destination;
    final points = [from, ...option.points];
    final tripId = ForumService.newClientId();
    try {
      final code = await _method.invokeMethod<String>('start', {
        'tripId': tripId,
        'destId': dest.id,
        'destName': dest.name,
        'kind': dest.type,
        'forumId': dest.forumId,
        'destLat': dest.point.latitude,
        'destLng': dest.point.longitude,
        'mode': mode,
        'distanceM': option.distanceM,
        'durationS': option.durationS,
        'lats': [for (final p in points) p.latitude],
        'lngs': [for (final p in points) p.longitude],
      });
      final result = switch (code) {
        'ok' => EvacStartResult.ok,
        'no_location_permission' => EvacStartResult.noLocationPermission,
        'notifications_disabled' => EvacStartResult.notificationsDisabled,
        _ => EvacStartResult.failed,
      };
      if (result == EvacStartResult.ok) {
        _lastError = '';
        _lastReroute = null;
        _route = option;
        _trip = EvacTripState(
          tripId: tripId,
          destId: dest.id,
          destName: dest.name,
          kind: dest.type,
          forumId: dest.forumId,
          destPoint: dest.point,
          mode: mode,
          totalM: option.distanceM.toDouble(),
          remainingM: option.distanceM.toDouble(),
          etaS: option.durationS.toDouble(),
        );
        await _saveRoute();
        notifyListeners();
      }
      return result;
    } on PlatformException catch (e) {
      debugPrint('evac start: $e');
      return EvacStartResult.failed;
    } on MissingPluginException {
      return EvacStartResult.unsupported;
    }
  }

  Future<bool> stop() async {
    if (!_supported) return false;
    final tripId = _trip?.tripId;
    try {
      await _method.invokeMethod<void>('stop');
      if (_trip?.tripId == tripId) {
        _trip = null;
        _clearRoute();
        notifyListeners();
      }
      return true;
    } on PlatformException catch (e) {
      debugPrint('evac stop: $e');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  void clearError() {
    if (_lastError.isEmpty) return;
    _lastError = '';
    notifyListeners();
  }

  void dismissArrived() {
    if (_trip?.arrived ?? false) {
      _trip = null;
      _clearRoute();
      notifyListeners();
    }
  }

  Future<bool> openSettings({String page = 'app'}) async {
    if (!_supported) return false;
    try {
      return await _method.invokeMethod<bool>('openSettings', {'page': page}) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  void _onEvent(dynamic raw) {
    if (raw is! Map) return;
    switch (raw['type']) {
      case 'state':
        final running = raw['running'] == true;
        final next = EvacTripState.fromMap(raw, rerouting: _rerouting);
        if (running) {
          _trip = next;
          _restoreRoute();
        } else if (!(_trip?.arrived ?? false)) {
          _trip = null;
          _clearRoute();
        }
        notifyListeners();
      case 'arrived':
        final t = _trip;
        if (t != null) {
          _trip = t.copyWith(
            stage: EvacStage.arrived,
            remainingM: 0,
            progress: 1,
            etaS: 0,
            rerouting: false,
            hasFix: true,
          );
          notifyListeners();
        }
      case 'stopped':
        _trip = null;
        _clearRoute();
        notifyListeners();
      case 'error':
        _lastError = '${raw['code'] ?? 'error'}';
        _trip = null;
        _clearRoute();
        notifyListeners();
      case 'offRoute':
        final lat = raw['lat'];
        final lng = raw['lng'];
        if (lat is num && lng is num) {
          unawaited(_reroute(LatLng(lat.toDouble(), lng.toDouble())));
        }
      case 'launch':
        onLaunch?.call(EvacLaunch.fromMap(raw));
    }
  }

  Future<void> _reroute(LatLng from) async {
    final trip = _trip;
    if (trip == null || trip.arrived || _rerouting) return;
    final direct = trip.kind == 'target' ? directRerouter : null;
    final fn = rerouter;
    if (direct == null && fn == null) return;
    final now = DateTime.now();
    final last = _lastReroute;
    if (last != null && now.difference(last) < rerouteCooldown) return;
    _lastReroute = now;
    _rerouting = true;
    _trip = trip.copyWith(rerouting: true);
    notifyListeners();
    try {
      final advice = await (direct == null
          ? fn!(from, trip.mode)
          : direct(from, trip));
      if (_trip?.tripId != trip.tripId) return;
      final all = [
        ...advice.options,
        if (advice.suggestPosko != null) advice.suggestPosko!,
      ];
      final match = all.where((o) => o.destination.id == trip.destId);
      if (match.isEmpty) return;
      final option = match.first;
      final points = [from, ...option.points];
      final updated = await _method.invokeMethod<bool>('updateRoute', {
        'distanceM': option.distanceM.toDouble(),
        'durationS': option.durationS.toDouble(),
        'lats': [for (final p in points) p.latitude],
        'lngs': [for (final p in points) p.longitude],
      });
      if (_trip?.tripId == trip.tripId && updated == true) {
        _route = option;
        await _saveRoute();
      }
    } catch (e) {
      debugPrint(
        'evac reroute failed: '
        '${e is ApiException ? 'api ${e.statusCode} ${e.code}' : e.runtimeType}',
      );
    } finally {
      _rerouting = false;
      if (_trip != null && _trip!.tripId == trip.tripId) {
        _trip = _trip!.copyWith(rerouting: false);
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
