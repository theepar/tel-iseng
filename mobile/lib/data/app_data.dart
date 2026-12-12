import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:latlong2/latlong.dart';

import '../models/hazard_summary.dart';
import 'api/api_client.dart';
import 'config.dart';
import 'format.dart';
import 'identity/device_identity.dart';
import 'models/models.dart';
import 'services/forum_service.dart';
import 'services/location_service.dart';
import 'services/alert_notifier.dart';
import 'services/notification_service.dart';
import 'services/push_service.dart';
import 'services/posko_service.dart';
import 'services/route_service.dart';
import 'services/sos_service.dart';
import 'store/local_store.dart';
import 'sync/sync_service.dart';
import 'tiles/offline_tiles.dart';

class HazardEvent {
  const HazardEvent({
    required this.id,
    required this.summary,
    required this.statusLabel,
    required this.isAlertRed,
    required this.timestampLabel,
    required this.occurredAt,
    required this.distanceKm,
  });

  final String id;
  final HazardSummary summary;
  final String statusLabel;
  final bool isAlertRed;
  final String timestampLabel;
  final DateTime occurredAt;
  final double distanceKm;
}

class AppData extends ChangeNotifier with WidgetsBindingObserver {
  AppData._demo() : isLive = false;

  AppData._live({
    required this.store,
    required this.api,
    required this.identity,
    required this.sync,
    required this.sos,
    required this.forums,
    required this.location,
    required this.notifications,
    required this.push,
    required this.tiles,
    required this.poskos,
    required this.routes,
  }) : isLive = true;

  static AppData instance = AppData._demo();

  final bool isLive;
  late final LocalStore store;
  late final ApiClient api;
  late final DeviceIdentity identity;
  late final SyncService sync;
  late final SosService sos;
  late final ForumService forums;
  late final LocationService location;
  late final NotificationService notifications;
  late final PushService push;
  late final OfflineTiles tiles;
  late final PoskoService poskos;
  late final RouteService routes;

  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  bool _syncing = false;
  bool online = true;
  ApiException? lastSyncError;
  List<HazardSummary> _hazards = const [];
  List<HazardEvent> _history = const [];

  @visibleForTesting
  static AppData offline(LocalStore store) {
    final identity = DeviceIdentity.ephemeral();
    final api = ApiClient(identity: identity, baseUrl: 'http://127.0.0.1:9');
    final data = AppData._live(
      store: store,
      api: api,
      identity: identity,
      sync: SyncService(api, store),
      sos: SosService(api, store),
      forums: ForumService(api, store),
      poskos: PoskoService(api),
      routes: RouteService(api, store),
      location: LocationService(),
      notifications: NotificationService(),
      push: PushService.disabled(),
      tiles: createOfflineTiles(
        regionSlug: AppConfig.defaultRegionSlug,
        apiBaseUrl: AppConfig.apiBaseUrl,
        store: store,
      ),
    );
    data._rebuild();
    return data;
  }

  static Future<void> init() async {
    if (instance.isLive) return;
    final store = await LocalStore.open();
    DeviceIdentity identity;
    try {
      identity = await DeviceIdentity.loadOrCreate(
        const FlutterSecureStorage(),
      );
    } catch (e) {
      debugPrint(
        'secure storage unavailable, using a temporary device key: $e',
      );
      identity = DeviceIdentity.ephemeral();
    }
    final api = ApiClient(identity: identity);
    final data = AppData._live(
      store: store,
      api: api,
      identity: identity,
      sync: SyncService(api, store),
      sos: SosService(api, store),
      forums: ForumService(api, store),
      poskos: PoskoService(api),
      routes: RouteService(api, store),
      location: LocationService(),
      notifications: NotificationService(),
      push: PushService(store: store),
      tiles: createOfflineTiles(
        regionSlug: AppConfig.defaultRegionSlug,
        apiBaseUrl: AppConfig.apiBaseUrl,
        store: store,
      ),
    );
    try {
      await data.tiles.init();
    } catch (e) {
      debugPrint('offline tiles init failed: $e');
    }
    instance = data;
    data._rebuild();
    data._start();
  }

  void _start() {
    location.addListener(_onLocation);
    tiles.addListener(notifyListeners);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_bootstrap());
    _timer = Timer.periodic(AppConfig.syncInterval, (_) => refresh());
    _connectivity = Connectivity().onConnectivityChanged.listen((results) {
      final nowOnline = results.any((r) => r != ConnectivityResult.none);
      final cameBack = nowOnline && !online;
      online = nowOnline;
      notifyListeners();
      if (cameBack) refresh();
    });
  }

  Future<void> _bootstrap() async {
    await notifications.init();
    await notifications.requestPermission();
    unawaited(
      push.start(regionSlug: sync.regionSlug, onWake: refresh),
    );
    final access = await location.refreshAccess();
    if (useGps) {
      if (access == LocationAccess.granted) {
        await location.start();
      } else if (access == LocationAccess.denied ||
          access == LocationAccess.unknown) {
        await location.request();
      }
    }
    await refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refresh();
      location.refreshAccess().then((a) {
        if (a == LocationAccess.granted) location.start();
      });
    }
  }

  Future<void> refresh() async {
    if (!isLive || _syncing) return;
    _syncing = true;
    try {
      final result = await sync.sync();
      lastSyncError = result.error;
      if (result.error == null) online = true;
      if (result.changed || _hazards.isEmpty) _rebuild();
      await notifyNewAlerts(notifications, result.newAlerts);
      await sos.flush();
      await forums.flushOutbox();
      unawaited(refreshRouteAdvice());
      unawaited(tiles.ensure(sync.tiles));
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  void _onLocation() {
    _rebuild();
    notifyListeners();
    if (online) unawaited(refreshRouteAdvice());
  }

  static const LatLng _demoUser = LatLng(-7.6267, 110.4567);

  TileProvider tileProvider() =>
      isLive ? tiles.provider() : NetworkTileProvider();

  bool get useGps => isLive && store.getBool('settings.precise_location', true);

  Future<void> setUseGps(bool enabled) async {
    if (!isLive) return;
    await store.setBool('settings.precise_location', enabled);
    if (enabled) {
      final access = await location.request();
      if (access == LocationAccess.deniedForever) {
        await location.openSettings();
      } else if (access == LocationAccess.serviceOff) {
        await location.openLocationSettings();
      }
    }
    _rebuild();
    notifyListeners();
  }

  LatLng get userPosition {
    if (!isLive) return _demoUser;
    final gps = useGps ? location.position : null;
    return gps ?? sync.pack?.region?.center ?? AppConfig.fallbackCenter;
  }

  bool get hasGpsFix => useGps && location.position != null;

  LatLng get mapCenter {
    if (!isLive) return HazardSummary.merapiSample.center;
    return sync.pack?.region?.center ?? AppConfig.fallbackCenter;
  }

  List<HazardSummary> get hazards =>
      isLive ? _hazards : HazardSummary.sampleHazards;

  List<HazardEvent> get history => _history;

  HazardSummary? get latestHazard {
    final list = hazards;
    if (list.isEmpty) return null;
    return ([
          ...list,
        ]..sort((a, b) => a.occurredMinutesAgo.compareTo(b.occurredMinutesAgo)))
        .first;
  }

  HazardSummary get evacuationTarget {
    if (!isLive) return HazardSummary.sampleHazards.first;
    final active = _hazards.where((h) => h.requiresEvacuation).toList();
    if (active.isNotEmpty) return active.first;
    if (_hazards.isNotEmpty) return _hazards.first;
    final region = sync.pack?.region;
    final plan = _planFor(null, mapCenter);
    return HazardSummary(
      name: region?.name ?? 'Wilayah',
      regionLabel: 'Tidak ada peringatan aktif',
      coordsAndUpdated: '${formatCoords(mapCenter)} · ${_updatedLabel()}',
      advisoryText: 'Belum ada status bahaya terbaru dari MAGMA. Tetap pantau informasi resmi BPBD.',
      center: mapCenter,
      timeValue: '-',
      scaleValue: '-',
      distanceValue: formatKm(_km(userPosition, mapCenter)),
      kind: HazardKind.volcano,
      occurredMinutesAgo: 1 << 30,
      requiresEvacuation: false,
      safeRadiusKm: 0,
      shelterPoint: plan?.point,
      officialRoute: plan?.routePoints ?? const [],
      evacTime: plan?.timeLabel,
      evacDistance: plan?.distanceLabel,
      evacCapacity: plan?.capacityLabel,
      shelterAddress: plan?.addressLabel,
      routeNote: plan?.noteLabel,
    );
  }

  List<EmergencyContactInfo> get contacts =>
      isLive ? sync.pack?.contacts ?? const [] : const [];

  List<Shelter> get shelters => isLive
      ? sync.pack?.shelters.where((s) => s.active).toList() ?? const []
      : const [];

  List<PoskoForum> get poskoForums => isLive ? sync.forums : const [];

  Shelter? shelterById(String id) =>
      isLive ? sync.pack?.shelters.where((s) => s.id == id).firstOrNull : null;

  String _updatedLabel() {
    final t = sync.magma?.fetchedAt ?? sync.lastSuccess;
    return t == null ? 'belum tersinkron' : 'Diperbarui ${formatClock(t)}';
  }

  double _km(LatLng a, LatLng b) =>
      const Distance().as(LengthUnit.Meter, a, b) / 1000.0;

  static const _adviceMaxAge = Duration(minutes: 30);
  static const _adviceRefreshAge = Duration(minutes: 5);
  static const double _adviceMaxDriftKm = 0.3;

  RouteOption? get _freshAdvice {
    final advice = routes.last;
    if (advice == null) return null;
    if (DateTime.now().difference(advice.fetchedAt) > _adviceMaxAge) {
      return null;
    }
    if (_km(advice.origin, userPosition) > 1.0) return null;
    return advice.best;
  }

  bool _fetchingAdvice = false;

  EvacProfile get evacProfile => isLive ? routes.profile : const EvacProfile();

  Future<void> setEvacProfile(EvacProfile profile) async {
    if (!isLive || profile == routes.profile) return;
    await routes.saveProfile(profile);
    notifyListeners();
    await refreshRouteAdvice(force: true);
  }

  Future<void> refreshRouteAdvice({bool force = false}) async {
    if (!isLive || _fetchingAdvice) return;
    final from = userPosition;
    final last = routes.last;
    if (!force &&
        last != null &&
        DateTime.now().difference(last.fetchedAt) < _adviceRefreshAge &&
        _km(last.origin, from) < _adviceMaxDriftKm) {
      return;
    }
    _fetchingAdvice = true;
    try {
      await routes.advice(from, heading: hasGpsFix ? location.heading : null);
      _rebuild();
      notifyListeners();
    } on ApiException catch (e) {
      debugPrint('route advice unavailable: ${e.statusCode} ${e.code}');
    } finally {
      _fetchingAdvice = false;
    }
  }

  _EvacPlan? _planFor(HazardKind? kind, LatLng hazardCenter) {
    final advised = _freshAdvice;
    if (advised != null) return _EvacPlan.fromAdvice(advised, userPosition);
    final pack = sync.pack;
    if (pack == null) return null;
    final active = pack.shelters
        .where((s) => s.active && s.type != 'health')
        .toList();
    if (active.isEmpty) return null;
    final kindName = kind?.name;
    final routes = pack.routes
        .where(
          (r) =>
              r.active &&
              r.points.length >= 2 &&
              (kindName == null || r.hazardTypes.contains(kindName)),
        )
        .toList();
    _EvacPlan? best;
    double bestScore = double.infinity;
    for (final r in routes) {
      final shelter = active.where((s) => s.id == r.toShelter).firstOrNull;
      if (shelter == null) continue;
      final score = _km(userPosition, r.points.first) + r.distanceM / 1000.0;
      if (score < bestScore) {
        bestScore = score;
        best = _EvacPlan.fromPack(shelter, r, 0);
      }
    }
    if (best != null) return best;
    final away = active.where((s) => _km(s.point, hazardCenter) > 0.5).toList();
    final pool = away.isEmpty ? active : away;
    pool.sort(
      (a, b) =>
          _km(userPosition, a.point).compareTo(_km(userPosition, b.point)),
    );
    return _EvacPlan.fromPack(
      pool.first,
      null,
      _km(userPosition, pool.first.point),
    );
  }

  void _rebuild() {
    if (!isLive) return;
    final now = DateTime.now();
    final user = userPosition;
    final magma = sync.magma;
    final codes = sync.pack?.region?.volcanoCodes ?? const <String>[];
    final out = <HazardSummary>[];
    final events = <HazardEvent>[];

    HazardSummary build({
      required String name,
      required String regionLabel,
      required String advisory,
      required LatLng center,
      required DateTime? at,
      required String scale,
      required HazardKind kind,
      required bool evacuate,
      required double radiusKm,
    }) {
      final plan = evacuate ? _planFor(kind, center) : null;
      final minutes = at == null
          ? 1 << 20
          : now.difference(at).inMinutes.clamp(0, 1 << 20);
      return HazardSummary(
        name: name,
        regionLabel: regionLabel,
        coordsAndUpdated:
            '${formatCoords(center)} · ${at == null ? _updatedLabel() : formatDayClock(at)}',
        advisoryText: advisory.isEmpty
            ? 'Ikuti arahan resmi petugas setempat.'
            : advisory,
        center: center,
        timeValue: at == null ? '-' : formatClock(at),
        scaleValue: scale,
        distanceValue: formatKm(_km(user, center)),
        kind: kind,
        occurredMinutesAgo: minutes,
        requiresEvacuation: evacuate,
        safeRadiusKm: radiusKm,
        shelterPoint: plan?.point,
        officialRoute: plan?.routePoints ?? const [],
        evacTime: plan?.timeLabel,
        evacDistance: plan?.distanceLabel,
        evacCapacity: plan?.capacityLabel,
        shelterAddress: plan?.addressLabel,
        routeNote: plan?.noteLabel,
      );
    }

    void addEvent(
      String id,
      HazardSummary s,
      String status,
      bool red,
      DateTime? at,
    ) {
      final when = at ?? magma?.fetchedAt ?? now;
      events.add(
        HazardEvent(
          id: id,
          summary: s,
          statusLabel: status,
          isAlertRed: red,
          timestampLabel: formatRelativeDayClock(when, now),
          occurredAt: when,
          distanceKm: _km(user, s.center),
        ),
      );
    }

    if (magma != null) {
      for (final v in magma.volcanoes) {
        if (v.point == null) continue;
        if (codes.isNotEmpty && !codes.contains(v.code)) continue;
        final eruption = magma.eruption?.code == v.code ? magma.eruption : null;
        final at = parseMagmaTime(eruption?.datetime ?? v.since);
        final s = build(
          name: 'Gunung ${v.name}',
          regionLabel:
              '${volcanoStatusLabel(v.level, v.status)}${eruption != null ? ' · Erupsi terbaru' : ''}',
          advisory: (eruption?.rekomendasi.isNotEmpty ?? false)
              ? eruption!.rekomendasi
              : v.rekomendasi,
          center: v.point!,
          at: at,
          scale: 'Level ${romanLevel(v.level)}',
          kind: HazardKind.volcano,
          evacuate: v.level >= 3,
          radiusKm: v.dangerRadiusKm ?? 0,
        );
        out.add(s);
        addEvent(
          'volcano:${v.code}:${v.level}',
          s,
          volcanoStatusLabel(v.level, v.status),
          v.level >= 3,
          at,
        );
      }
      final eq = magma.earthquake;
      if (eq != null && eq.point != null) {
        final at = parseMagmaTime(eq.datetime);
        final mag = eq.magnitude == null
            ? ''
            : 'M ${eq.magnitude!.toStringAsFixed(1)}';
        final s = build(
          name: 'Gempa ${mag.isEmpty ? 'Bumi' : mag}',
          regionLabel: [
            if (eq.depth.isNotEmpty) 'Kedalaman ${eq.depth}',
            eq.tsunami ? 'Berpotensi tsunami' : 'Tidak berpotensi tsunami',
          ].join(' · '),
          advisory: eq.rekomendasi,
          center: eq.point!,
          at: at,
          scale: mag.isEmpty ? '-' : mag,
          kind: HazardKind.earthquake,
          evacuate: eq.tsunami,
          radiusKm: 0,
        );
        out.add(s);
        addEvent(
          'eq:${eq.id}',
          s,
          eq.tsunami ? 'Potensi Tsunami' : 'Gempa Terkini',
          eq.tsunami,
          at,
        );
      }
      final gm = magma.groundMovement;
      if (gm != null && gm.point != null) {
        final at = parseMagmaTime(gm.datetime);
        final s = build(
          name: 'Gerakan Tanah${gm.area.isEmpty ? '' : ' ${gm.area}'}',
          regionLabel: gm.area.isEmpty ? 'Laporan gerakan tanah' : gm.area,
          advisory: gm.rekomendasi,
          center: gm.point!,
          at: at,
          scale: 'Waspada',
          kind: HazardKind.landslide,
          evacuate: false,
          radiusKm: 0,
        );
        out.add(s);
        addEvent('gm:${gm.id}', s, 'Gerakan Tanah', false, at);
      }
    }

    final nowSec = now.millisecondsSinceEpoch ~/ 1000;
    for (final a in sync.alerts) {
      final p = a.point;
      if (p == null) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(a.ts * 1000);
      final kind = a.kind == 'earthquake'
          ? HazardKind.earthquake
          : HazardKind.volcano;
      final red = a.kind == 'eruption' || a.tsunami || a.to >= 3;
      final s = build(
        name: alertTitle(a),
        regionLabel: alertBody(a),
        advisory: alertBody(a),
        center: p,
        at: at,
        scale: a.kind == 'earthquake' && a.magnitude != null
            ? 'M ${a.magnitude!.toStringAsFixed(1)}'
            : a.kind == 'volcano_level'
            ? 'Level ${romanLevel(a.to)}'
            : 'Erupsi',
        kind: kind,
        evacuate: red && a.exp > nowSec,
        radiusKm: a.radiusKm ?? 0,
      );
      final active = a.exp > nowSec;
      if (active && magma == null) out.add(s);
      addEvent(
        'alert:${a.id}',
        s,
        active ? 'Peringatan Aktif' : 'Peringatan',
        red,
        at,
      );
    }

    _hazards = out;
    final seen = <String>{};
    _history = _mergeHistory(events).where((e) => seen.add(e.id)).toList()
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  }

  List<HazardEvent> _mergeHistory(List<HazardEvent> current) {
    final stored = store.getMapList('history.events');
    final byId = <String, Map<String, dynamic>>{
      for (final e in stored) '${e['id']}': e,
    };
    for (final e in current) {
      byId[e.id] = _eventJson(e);
    }
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 60))
        .millisecondsSinceEpoch;
    final kept = byId.values
        .where((e) => ((e['at'] as num?) ?? 0) >= cutoff)
        .toList();
    unawaited(store.setJson('history.events', kept));
    final user = userPosition;
    final now = DateTime.now();
    return [for (final j in kept) ?_eventFromJson(j, user, now)];
  }

  Map<String, dynamic> _eventJson(HazardEvent e) => {
    'id': e.id,
    'name': e.summary.name,
    'region': e.summary.regionLabel,
    'advisory': e.summary.advisoryText,
    'lat': e.summary.center.latitude,
    'lng': e.summary.center.longitude,
    'scale': e.summary.scaleValue,
    'kind': e.summary.kind.name,
    'status': e.statusLabel,
    'red': e.isAlertRed,
    'at': e.occurredAt.millisecondsSinceEpoch,
  };

  HazardEvent? _eventFromJson(
    Map<String, dynamic> j,
    LatLng user,
    DateTime now,
  ) {
    final lat = j['lat'];
    final lng = j['lng'];
    final at = j['at'];
    if (lat is! num || lng is! num || at is! num) return null;
    final when = DateTime.fromMillisecondsSinceEpoch(at.toInt());
    final center = LatLng(lat.toDouble(), lng.toDouble());
    final kind =
        HazardKind.values.where((k) => k.name == j['kind']).firstOrNull ??
        HazardKind.volcano;
    final km = _km(user, center);
    return HazardEvent(
      id: '${j['id']}',
      summary: HazardSummary(
        name: '${j['name'] ?? ''}',
        regionLabel: '${j['region'] ?? ''}',
        coordsAndUpdated: '${formatCoords(center)} · ${formatDayClock(when)}',
        advisoryText: '${j['advisory'] ?? ''}',
        center: center,
        timeValue: formatRelativeShort(when, now),
        scaleValue: '${j['scale'] ?? '-'}',
        distanceValue: formatKm(km),
        kind: kind,
        occurredMinutesAgo: now.difference(when).inMinutes.clamp(0, 1 << 20),
      ),
      statusLabel: '${j['status'] ?? ''}',
      isAlertRed: j['red'] == true,
      timestampLabel: formatRelativeDayClock(when, now),
      occurredAt: when,
      distanceKm: km,
    );
  }

  Future<void> purgeMagmaCache() async {
    if (!isLive) return;
    for (final k in ['magma', 'magma_version', 'alerts', 'alerts_cursor']) {
      await store.remove('sync.${sync.regionSlug}.$k');
    }
    await store.remove('history.events');
    sync.magma = null;
    _rebuild();
    notifyListeners();
    await refresh();
  }

  Future<bool> reportSos() async {
    if (!isLive) return false;
    return sos.report();
  }

  Future<bool> reportClosure({
    required LatLng point,
    required String kind,
  }) async {
    try {
      await api.post(
        '/api/regions/${sync.regionSlug}/closures',
        body: {'lat': point.latitude, 'lng': point.longitude, 'kind': kind},
      );
      await refresh();
      return true;
    } on ApiException {
      return false;
    }
  }

  Future<bool> voteClosure(String closureId, {required bool blocked}) async {
    try {
      await api.post(
        '/api/regions/${sync.regionSlug}/closures/$closureId/votes',
        body: {'blocked': blocked},
      );
      await refresh();
      return true;
    } on ApiException {
      return false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _connectivity?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class _EvacPlan {
  _EvacPlan({
    required this.point,
    required this.name,
    required this.address,
    required this.capacity,
    required this.routePoints,
    required this.distanceKm,
    required this.minutes,
    required this.note,
  });

  factory _EvacPlan.fromPack(
    Shelter shelter,
    EvacRoute? route,
    double directKm,
  ) {
    final km = route != null ? route.distanceM / 1000.0 : directKm;
    return _EvacPlan(
      point: shelter.point,
      name: shelter.name,
      address: shelter.address,
      capacity: shelter.capacity,
      routePoints: route?.points ?? const [],
      distanceKm: km,
      minutes: route != null && route.estWalkMin > 0
          ? route.estWalkMin
          : (km / 4.5 * 60).round(),
      note: route == null
          ? 'Belum ada jalur resmi. Menuju titik aman terdekat.'
          : (route.notes.isEmpty ? route.name : route.notes),
    );
  }

  factory _EvacPlan.fromAdvice(RouteOption option, LatLng user) {
    final d = option.destination;
    final note = [
      ...option.warnings,
      ...option.reasons,
    ].where((t) => t.isNotEmpty).take(2).join(' ');
    return _EvacPlan(
      point: d.point,
      name: d.name,
      address: d.address,
      capacity: d.capacity,
      routePoints: [user, ...option.points],
      distanceKm: option.distanceM / 1000.0,
      minutes: (option.durationS / 60).ceil(),
      note: note.isEmpty ? 'Rute disarankan server.' : note,
    );
  }

  final LatLng point;
  final String name;
  final String address;
  final int capacity;
  final List<LatLng> routePoints;
  final double distanceKm;
  final int minutes;
  final String note;

  String get timeLabel => '$minutes mnt';

  String get distanceLabel => formatKm(distanceKm);

  String get capacityLabel => capacity > 0 ? '$capacity slot' : '-';

  String get addressLabel => address.isEmpty ? name : '$name — $address';

  String get noteLabel => note;
}
