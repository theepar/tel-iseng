import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../features/history/data/magma_history.dart';
import '../features/history/data/safety_guide.dart';
import '../features/hazard/data/magma_map.dart';
import '../features/hazard/models/hazard_summary.dart';
import 'network/api_client.dart';
import 'config.dart';
import 'utils/format.dart';
import 'identity/device_identity.dart';
import 'models/models.dart';
import '../features/posko/data/forum_service.dart';
import 'location/last_fix.dart';
import 'location/location_service.dart';
import 'notifications/alert_notifier.dart';
import 'notifications/notification_service.dart';
import 'notifications/push_service.dart';
import 'notifications/simulation_schedule.dart';
import '../features/posko/data/posko_service.dart';
import '../features/evacuation/data/route_service.dart';
import '../features/sos/data/sos_service.dart';
import 'storage/local_store.dart';
import 'sync/bundled_pack.dart';
import 'sync/sync_service.dart';
import 'tiles/offline_tiles.dart';
import 'tiles/stacked_tile_provider.dart';
import 'tiles/tile_policy.dart';
import 'tiles/vector_maps.dart';

typedef _TilePacks = ({
  OfflineTiles region,
  OfflineTiles base,
  TilePolicy policy,
});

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
  final double? distanceKm;
}

class AppData extends ChangeNotifier with WidgetsBindingObserver {
  AppData._({
    required this.store,
    required this.api,
    required this.sync,
    required this.sos,
    required this.forums,
    required this.location,
    required this.notifications,
    required this.push,
    required this.tiles,
    required this.baseTiles,
    required this.tilePolicy,
    required this.poskos,
    required this.routes,
    bool vectorEnabled = true,
  }) : vectorMaps = VectorMaps(store, api, tilePolicy, enabled: vectorEnabled);

  static late AppData instance;
  static bool _initialized = false;

  late final LocalStore store;
  late final ApiClient api;
  DeviceIdentity get identity => api.identity;
  late final SyncService sync;
  late final SosService sos;
  late final ForumService forums;
  late final LocationService location;
  late final NotificationService notifications;
  late final PushService push;
  late final OfflineTiles tiles;
  late final OfflineTiles baseTiles;
  late final TilePolicy tilePolicy;
  final VectorMaps vectorMaps;
  final _tileRefreshes = StreamController<void>.broadcast();
  late final PoskoService poskos;
  late final RouteService routes;

  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  bool _syncing = false;
  bool _pushRefreshPending = false;
  bool online = true;
  ApiException? lastSyncError;
  List<HazardSummary> _hazards = const [];
  List<HazardEvent> _history = const [];

  @visibleForTesting
  static AppData offline(
    LocalStore store, {
    LocationService? location,
    http.Client? client,
  }) {
    final identity = DeviceIdentity.ephemeral();
    final api = ApiClient(
      identity: identity,
      client: client,
      baseUrl: 'http://127.0.0.1:9',
    );
    final packs = _createTiles(store);
    final data = AppData._(
      store: store,
      api: api,
      sync: SyncService(api, store),
      sos: SosService(api, store),
      forums: ForumService(api, store, baseUrl: 'http://127.0.0.1:9'),
      poskos: PoskoService(api),
      routes: RouteService(api, store),
      location: location ?? LocationService(),
      notifications: NotificationService(),
      push: PushService.disabled(),
      tiles: packs.region,
      baseTiles: packs.base,
      tilePolicy: packs.policy,
      vectorEnabled: false,
    );
    data._rebuild();
    return data;
  }

  static Future<void> init({
    Future<void>? firstScreenVisible,
    void Function(LocalStore store)? onStoreReady,
  }) async {
    if (_initialized) return;
    final store = await LocalStore.open();
    onStoreReady?.call(store);
    final packs = _createTiles(store);
    final (core, _) = await (_loadCore(store), _initTiles(packs)).wait;
    final (api, sync) = core;
    final data = AppData._(
      store: store,
      api: api,
      sync: sync,
      sos: SosService(api, store),
      forums: ForumService(api, store),
      poskos: PoskoService(api),
      routes: RouteService(api, store),
      location: LocationService(),
      notifications: NotificationService(),
      push: PushService(store: store),
      tiles: packs.region,
      baseTiles: packs.base,
      tilePolicy: packs.policy,
    );
    instance = data;
    _initialized = true;
    data._rebuild();
    data._start(firstScreenVisible);
  }

  static const personalKeys = [
    'profile.display_name',
    'profile.evac',
    'forum.outbox',
    'forum.rename',
    'sos.contacts',
    'sos.my_name',
    'sos.queue',
    'evac.active_route',
  ];

  Future<AccountDeletion> deleteAccount({
    Future<DeviceIdentity> Function()? replacement,
  }) async {
    final summary = await api.retire(replacement ?? _newIdentity);
    for (final key in personalKeys) {
      await store.setString(key, null);
    }
    notifyListeners();
    return AccountDeletion.fromJson(summary);
  }

  static Future<DeviceIdentity> _newIdentity() async {
    const storage = FlutterSecureStorage();
    try {
      await DeviceIdentity.forget(storage);
      return await DeviceIdentity.loadOrCreate(storage);
    } catch (e) {
      debugPrint(
        'secure storage unavailable, using a temporary device key: $e',
      );
      return DeviceIdentity.ephemeral();
    }
  }

  static Future<(ApiClient, SyncService)> _loadCore(LocalStore store) async {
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
    final sync = SyncService(api, store);
    sync.pack ??= await loadBundledPack(AppConfig.regionalPackSlug);
    return (api, sync);
  }

  static _TilePacks _createTiles(LocalStore store) {
    final policy = TilePolicy(store, isMetered: _onMobileData);
    OfflineTiles pack(String slug) => createOfflineTiles(
      regionSlug: slug,
      apiBaseUrl: AppConfig.apiBaseUrl,
      store: store,
      policy: policy,
    );
    return (
      region: pack(AppConfig.regionalPackSlug),
      base: pack(AppConfig.basemapSlug),
      policy: policy,
    );
  }

  static Future<bool> _onMobileData() async {
    try {
      final links = await Connectivity().checkConnectivity();
      return links.contains(ConnectivityResult.mobile) &&
          !links.contains(ConnectivityResult.wifi) &&
          !links.contains(ConnectivityResult.ethernet);
    } on Object {
      return false;
    }
  }

  static Future<void> _initTiles(_TilePacks packs) => Future.wait([
    for (final pack in [packs.base, packs.region]) _initPack(pack),
  ]);

  static Future<void> _initPack(OfflineTiles pack) async {
    try {
      await pack.init();
    } catch (e) {
      debugPrint('offline tiles init failed: $e');
    }
  }

  void _start(Future<void>? firstScreenVisible) {
    location.addListener(_onLocation);
    var lastTiles = _tilesSignature();
    var tileRevisions = (tiles.revision, baseTiles.revision);
    void onTilesChanged() {
      final revisions = (tiles.revision, baseTiles.revision);
      if (revisions != tileRevisions) {
        tileRevisions = revisions;
        _tileRefreshes.add(null);
      }
      final now = _tilesSignature();
      if (now == lastTiles) return;
      lastTiles = now;
      notifyListeners();
    }

    tiles.addListener(onTilesChanged);
    baseTiles.addListener(onTilesChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_bootstrap(firstScreenVisible));
    _timer = Timer.periodic(AppConfig.syncInterval, (_) => refresh());
    _connectivity = Connectivity().onConnectivityChanged.listen((results) {
      if (results.contains(ConnectivityResult.wifi) ||
          results.contains(ConnectivityResult.ethernet)) {
        unawaited(_ensureTiles());
      }
      final nowOnline = results.any((r) => r != ConnectivityResult.none);
      if (nowOnline == online) return;
      final cameBack = nowOnline && !online;
      online = nowOnline;
      unawaited(vectorMaps.refresh(online));
      notifyListeners();
      if (cameBack) refresh();
    });
  }

  Future<void> _notifyGate = Future<void>.value();

  Future<void> _bootstrap(Future<void>? firstScreenVisible) async {
    await notifications.init();
    unawaited(
      push.start(regionSlug: sync.regionSlug, onWake: _refreshAfterPush),
    );
    final access = await location.refreshAccess();
    if (useGps && access == LocationAccess.granted) unawaited(location.start());
    if (firstScreenVisible != null) await firstScreenVisible;
    final synced = refresh();
    final asked = notifications.requestPermission();
    _notifyGate = asked.then((_) {}, onError: (Object _) {});
    await asked;
    unawaited(restoreSimulation());
    if (useGps &&
        (access == LocationAccess.denied || access == LocationAccess.unknown)) {
      unawaited(location.request());
    }
    await synced;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (simulationIssue != null) unawaited(restoreSimulation());
      refresh();
      location.refreshAccess().then((a) {
        if (useGps && a == LocationAccess.granted) unawaited(location.start());
      });
    }
  }

  SimulationSchedule get simulationSchedule => SimulationSchedule.fromStored(
    store.getString(SimulationSchedule.storageKey),
  );
  SimulationIssue? simulationIssue;
  bool _applyingSimulation = false;

  Future<void> restoreSimulation() async {
    final saved = simulationSchedule;
    if (saved == SimulationSchedule.off || _applyingSimulation) return;
    await _applySimulation(saved, restore: true);
  }

  Future<SimulationIssue?> saveSimulation(SimulationSchedule schedule) =>
      _applySimulation(schedule, restore: false);

  Future<SimulationIssue?> _applySimulation(
    SimulationSchedule schedule, {
    required bool restore,
  }) async {
    if (_applyingSimulation) return SimulationIssue.failed;
    _applyingSimulation = true;
    final previous = simulationSchedule;
    try {
      final issue = await notifications.applySimulation(
        schedule,
        requestAccess: !restore,
      );
      if (issue == null && !restore) {
        try {
          await store.setString(SimulationSchedule.storageKey, schedule.label);
        } catch (e) {
          debugPrint('simulation preference failed: $e');
          await notifications.applySimulation(previous, requestAccess: false);
          return SimulationIssue.failed;
        }
      }
      if (issue == null || restore || issue == SimulationIssue.permission) {
        simulationIssue = issue;
      }
      return issue;
    } finally {
      _applyingSimulation = false;
      notifyListeners();
    }
  }

  Future<void> _refreshAfterPush() async {
    if (_syncing) {
      _pushRefreshPending = true;
      return;
    }
    await refresh();
  }

  Future<void> refresh() async {
    if (_syncing) return;
    _syncing = true;
    unawaited(vectorMaps.refresh(online));
    var notify = false;
    try {
      final wasOnline = online;
      final asOf = sync.statusAsOf;
      final result = await sync.sync();
      lastSyncError = result.error;
      if (result.error == null) online = true;
      if (online != wasOnline) unawaited(vectorMaps.refresh(online));
      if (online != wasOnline || sync.statusAsOf != asOf) notify = true;
      if (result.changed || _hazards.isEmpty) {
        _rebuild();
        notify = true;
      }
      if (result.newAlerts.isNotEmpty) {
        unawaited(
          _notifyGate
              .then((_) => notifyNewAlerts(notifications, result.newAlerts))
              .catchError((Object e) {
                debugPrint('alert notification failed: $e');
              }),
        );
      }
      await sos.flush();
      await forums.flushOutbox();
      unawaited(refreshRouteAdvice());
      unawaited(refreshNearbyPoints());
      unawaited(_ensureTiles());
    } finally {
      _syncing = false;
      if (notify) notifyListeners();
      if (_pushRefreshPending) {
        _pushRefreshPending = false;
        unawaited(refresh());
      }
    }
  }

  void _onLocation() {
    final fix = location.position;
    if (fix != null) unawaited(saveLastFix(store, fix));
    _rebuild();
    notifyListeners();
    if (online) {
      unawaited(refreshRouteAdvice());
      unawaited(refreshNearbyPoints());
    }
  }

  TileProvider tileProvider() => StackedTileProvider([tiles, baseTiles]);

  Stream<void> get tileRefreshes => _tileRefreshes.stream;

  (
    OfflineTilesState,
    int,
    TileHold,
    double?,
    OfflineTilesState,
    int,
    TileHold,
    double?,
  )
  _tilesSignature() => (
    tiles.state,
    tiles.installedBytes,
    tiles.hold,
    tiles.progress,
    baseTiles.state,
    baseTiles.installedBytes,
    baseTiles.hold,
    baseTiles.progress,
  );

  Future<void> _ensureTiles({bool force = false}) => Future.wait([
    tiles.ensure(sync.tiles, force: force),
    baseTiles.ensure(sync.baseTiles, force: force),
  ]);

  TileNetwork get tileNetwork => tilePolicy.network;

  int get baseTilesSizeBytes => _sizeOf(sync.baseTiles);

  int get regionTilesSizeBytes => _sizeOf(sync.tiles);

  static int _sizeOf(Map<String, dynamic>? info) =>
      (info?['size_bytes'] as num?)?.toInt() ?? 0;

  Future<void> setTileNetwork(TileNetwork value) async {
    await tilePolicy.setNetwork(value);
    notifyListeners();
    unawaited(_ensureTiles());
    unawaited(vectorMaps.retryQueue());
  }

  Future<void> downloadTilesNow() => _ensureTiles(force: true);

  static const _islandSelectionKey = 'offline_maps.selected_islands';

  Set<String> get selectedIslandPacks {
    final raw = store.getJson(_islandSelectionKey);
    if (raw is! List) return const {};
    return raw.whereType<String>().toSet();
  }

  Future<void> toggleIslandPack(String islandId) async {
    final next = selectedIslandPacks.toSet();
    if (!next.add(islandId)) next.remove(islandId);
    await store.setJson(_islandSelectionKey, next.toList()..sort());
    notifyListeners();
  }

  Future<void> downloadSelectedIslands() async {
    await _ensureTiles(force: true);
    final selected = selectedIslandPacks;
    for (final pack in vectorMaps.packs) {
      final slug = pack.slug.toLowerCase();
      if (selected.any(slug.contains)) {
        if (pack.tiles.hold == TileHold.needsChoice) {
          vectorMaps.approveCellular(pack);
        } else {
          vectorMaps.enqueue(pack);
        }
      }
    }
  }

  static const int defaultNearestRadiusKm = 15;

  int get nearestRadiusKm =>
      store.getInt('settings.nearest_radius_km', defaultNearestRadiusKm);

  Future<void> setNearestRadiusKm(int km) async {
    await store.setInt('settings.nearest_radius_km', km.clamp(5, 100));
    notifyListeners();
  }

  bool get useGps => store.getBool('settings.precise_location', true);

  Future<void> setUseGps(bool enabled) async {
    await store.setBool('settings.precise_location', enabled);
    if (enabled) {
      final access = await location.request();
      if (access == LocationAccess.deniedForever) {
        await location.openSettings();
      } else if (access == LocationAccess.serviceOff) {
        await location.openLocationSettings();
      }
    } else {
      location.stop();
    }
    _rebuild();
    notifyListeners();
  }

  LatLng get userPosition {
    final gps = useGps ? location.position : null;
    return gps ?? sync.pack?.region?.center ?? AppConfig.indonesiaCenter;
  }

  LatLng? get gpsPosition => useGps ? location.position : null;
  bool get hasGpsFix => gpsPosition != null;
  bool get hasHazardZoneData => sync.pack?.hazardZones.isNotEmpty ?? false;

  String _distanceFromGps(LatLng point) {
    final gps = gpsPosition;
    return gps == null ? '-' : formatKm(_km(gps, point));
  }

  LatLng get mapCenter => gpsPosition ?? evacuationTarget.center;

  LatLng? get regionalPackCenter => sync.pack?.region?.center;

  List<HazardSummary> get hazards => _hazards;

  List<HazardEvent> get history => _history;

  static String _titleCaseWords(String s) => s
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map(
        (w) => w.length == 1
            ? w.toUpperCase()
            : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}',
      )
      .join(' ');

  bool _sameEvent(MagmaPoint p, LatLng? point, DateTime? at) {
    final own = parseMagmaTime(p.datetime);
    return point != null &&
        own != null &&
        at != null &&
        _km(point, p.point) < 0.5 &&
        at.difference(own).inMinutes.abs() < 1;
  }

  String? _latestAdvice(MagmaPoint p, MagmaEvent? event) {
    if (event == null || event.rekomendasi.isEmpty) return null;
    final at = parseMagmaTime(event.datetime);
    return _sameEvent(p, event.point, at) ? event.rekomendasi : null;
  }

  String _richAdvisoryFor(MagmaPoint p, HazardKind kind) {
    final magma = sync.magma;
    if (magma != null) {
      final latest = _latestAdvice(p, switch (kind) {
        HazardKind.volcano => magma.eruption,
        HazardKind.earthquake || HazardKind.tsunami => magma.earthquake,
        HazardKind.landslide => magma.groundMovement,
      });
      if (latest != null) return latest;
      if (kind == HazardKind.volcano) {
        for (final v in magma.volcanoes) {
          if (v.rekomendasi.isEmpty) continue;
          final sameName = v.name.toLowerCase() == p.name.toLowerCase();
          final near = v.point != null && _km(v.point!, p.point) < 5;
          if (sameName || near) return v.rekomendasi;
        }
      }
    }
    for (final e in MagmaHistoryStore.events.value) {
      if (e.summary.kind == kind &&
          e.summary.advisoryText.isNotEmpty &&
          _sameEvent(p, e.summary.center, e.occurredAt)) {
        return e.summary.advisoryText;
      }
    }
    return [
      p.radiusKm > 0
          ? 'Radius bahaya hingga ${formatKm(p.radiusKm)}. Ikuti arahan resmi petugas setempat.'
          : 'Ikuti arahan resmi petugas setempat.',
      if (kind == HazardKind.landslide) landslideGuide,
    ].join('\n\n');
  }

  HazardSummary magmaSummary(MagmaPoint p) {
    final at = parseMagmaTime(p.datetime);
    final dateOnly = isDateOnly(p.datetime);
    final volcano = p.kind == MagmaPointKind.volcano;
    final (kind, type) = switch (p.kind) {
      MagmaPointKind.volcano => (HazardKind.volcano, 'Gunung api'),
      MagmaPointKind.eruption => (HazardKind.volcano, 'Erupsi'),
      MagmaPointKind.earthquake => (
        p.tsunami ? HazardKind.tsunami : HazardKind.earthquake,
        p.tsunami ? 'Gempa bumi · Berpotensi tsunami' : 'Gempa bumi',
      ),
      MagmaPointKind.movement => (HazardKind.landslide, 'Gerakan tanah'),
    };
    var title = p.name.isEmpty ? type : p.name;
    var scale = switch (p.kind) {
      MagmaPointKind.volcano => 'Level ${romanLevel(p.level)}',
      MagmaPointKind.eruption => 'Erupsi',
      MagmaPointKind.movement => 'Waspada',
      MagmaPointKind.earthquake => '-',
    };
    if (p.kind == MagmaPointKind.earthquake) {
      final m = RegExp(
        r'^M\s*(\d+(?:\.\d+)?)\s*(.*)$',
        caseSensitive: false,
      ).firstMatch(p.name.trim());
      if (m != null) {
        scale = 'M ${m.group(1)}';
        final place = _titleCaseWords(m.group(2) ?? '');
        title = place.isEmpty ? 'Gempa Bumi' : 'Gempa $place';
      } else if (p.name.isNotEmpty) {
        title = 'Gempa ${_titleCaseWords(p.name)}';
      }
    } else if (volcano || p.kind == MagmaPointKind.eruption) {
      title = title.toLowerCase().startsWith('gunung ')
          ? title
          : 'Gunung $title';
    }
    final evacuate =
        p.tsunami ||
        p.kind == MagmaPointKind.eruption ||
        (p.kind == MagmaPointKind.volcano && p.level >= 3);
    final mins = at == null
        ? (1 << 20)
        : DateTime.now().difference(at).inMinutes.clamp(0, 1 << 20);
    final plan = evacuate ? _planFor(kind, p.point) : null;
    return HazardSummary(
      name: title,
      regionLabel: volcano
          ? 'Status ${volcanoStatusLabel(p.level, p.status)}'
          : type,
      coordsAndUpdated:
          '${formatCoords(p.point)} · ${at == null
              ? _updatedLabel()
              : dateOnly
              ? formatDay(at)
              : formatDayClock(at)}',
      advisoryText: _richAdvisoryFor(p, kind),
      center: p.point,
      timeValue: at == null
          ? '-'
          : dateOnly
          ? formatDaysAgo(at, DateTime.now())
          : formatRelativeShort(at, DateTime.now()),
      scaleValue: scale,
      distanceValue: _distanceFromGps(p.point),
      area: p.area,
      kind: kind,
      occurredMinutesAgo: mins,
      requiresEvacuation: evacuate,
      safeRadiusKm: p.radiusKm,
      shelterPoint: plan?.point,
      officialRoute: plan?.routePoints ?? const [],
      evacTime: plan?.timeLabel,
      evacDistance: plan?.distanceLabel,
      evacCapacity: plan?.capacityLabel,
      shelterAddress: plan?.addressLabel,
      routeNote: plan?.noteLabel,
      routeOption: plan?.option,
    );
  }

  List<HazardSummary> _collectAllHazards() {
    final list = _hazards.toList();
    bool hasCandidate(String name, LatLng point) {
      final lower = name.toLowerCase();
      return list.any(
        (h) => h.name.toLowerCase() == lower || _km(h.center, point) < 5,
      );
    }

    final magma = sync.magma;
    if (magma != null) {
      final now = DateTime.now();
      for (final v in magma.volcanoes) {
        if (v.point == null) continue;
        final name = 'Gunung ${v.name}';
        if (hasCandidate(name, v.point!)) continue;
        final at = parseMagmaTime(v.since);
        final evacuate = v.level >= 3;
        final plan = evacuate ? _planFor(HazardKind.volcano, v.point!) : null;
        list.add(
          HazardSummary(
            name: name,
            regionLabel: volcanoStatusLabel(v.level, v.status),
            coordsAndUpdated:
                '${formatCoords(v.point!)} · ${at == null ? _updatedLabel() : formatDayClock(at)}',
            advisoryText: v.rekomendasi.isEmpty
                ? 'Ikuti arahan resmi petugas setempat.'
                : v.rekomendasi,
            center: v.point!,
            timeValue: at == null ? '-' : formatRelativeShort(at, now),
            scaleValue: 'Level ${romanLevel(v.level)}',
            distanceValue: _distanceFromGps(v.point!),
            kind: HazardKind.volcano,
            occurredMinutesAgo: at == null
                ? (1 << 20)
                : now.difference(at).inMinutes.clamp(0, 1 << 20),
            requiresEvacuation: evacuate,
            safeRadiusKm: v.dangerRadiusKm ?? 0,
            shelterPoint: plan?.point,
            officialRoute: plan?.routePoints ?? const [],
            evacTime: plan?.timeLabel,
            evacDistance: plan?.distanceLabel,
            evacCapacity: plan?.capacityLabel,
            shelterAddress: plan?.addressLabel,
            routeNote: plan?.noteLabel,
            routeOption: plan?.option,
          ),
        );
      }
    }

    for (final p in MagmaMapStore.points.value) {
      final summary = magmaSummary(p);
      if (hasCandidate(summary.name, summary.center)) continue;
      list.add(summary);
    }
    return list;
  }

  HazardSummary? get latestHazard {
    final list = _collectAllHazards()
        .where((h) => h.isCurrent || h.requiresEvacuation)
        .toList();
    if (list.isEmpty) return null;
    final gps = gpsPosition;
    list.sort((a, b) {
      if (gps != null) {
        final byDist = _km(gps, a.center).compareTo(_km(gps, b.center));
        if (byDist != 0) return byDist;
      }
      return a.occurredMinutesAgo.compareTo(b.occurredMinutesAgo);
    });
    return list.first;
  }

  HazardSummary get evacuationTarget {
    final hazards = _collectAllHazards()
      ..sort((a, b) => a.occurredMinutesAgo.compareTo(b.occurredMinutesAgo));
    final gps = gpsPosition;
    if (gps != null) {
      final radius = nearestRadiusKm;
      HazardSummary? nearest;
      double nearestKm = double.infinity;
      for (final hazard in hazards) {
        if (!hazard.isCurrent && !hazard.requiresEvacuation) continue;
        final km = _km(gps, hazard.center);
        if (km <= radius && km < nearestKm) {
          nearest = hazard;
          nearestKm = km;
        }
      }
      if (nearest != null) return nearest;
    }
    if (hazards.isNotEmpty) return hazards.first;

    final plan = gps == null ? null : _planFor(null, gps);
    return HazardSummary(
      name: 'Data bahaya belum tersedia',
      regionLabel: '',
      coordsAndUpdated: '',
      advisoryText: 'Belum ada pembaruan bahaya yang dapat ditampilkan. Ikuti informasi resmi setempat.',
      center: gps ?? AppConfig.indonesiaCenter,
      timeValue: '-',
      scaleValue: '-',
      distanceValue: '-',
      kind: HazardKind.volcano,
      occurredMinutesAgo: 1 << 30,
      requiresEvacuation: false,
      safeRadiusKm: 0,
      hasHazardData: false,
      shelterPoint: plan?.point,
      officialRoute: plan?.routePoints ?? const [],
      evacTime: plan?.timeLabel,
      evacDistance: plan?.distanceLabel,
      evacCapacity: plan?.capacityLabel,
      shelterAddress: plan?.addressLabel,
      routeNote: plan?.noteLabel,
      routeOption: plan?.option,
    );
  }

  List<EmergencyContactInfo> get contacts {
    final nonDigits = RegExp(r'\D');
    String digits(EmergencyContactInfo contact) =>
        contact.phone.replaceAll(nonDigits, '');
    final gps = gpsPosition;
    final usePack = _usePackContacts(gps);
    final contacts = <String, EmergencyContactInfo>{
      if (usePack)
        for (final contact
            in sync.pack?.contacts ?? const <EmergencyContactInfo>[])
          if (digits(contact).isNotEmpty &&
              !digits(contact).startsWith('08000000'))
            contact.id: contact,
    };
    final localBpbd = _localBpbdFor(gps);
    if (localBpbd != null && !contacts.values.any((c) => c.type == 'bpbd')) {
      contacts.putIfAbsent(localBpbd.id, () => localBpbd);
    }
    for (final contact in _emergencyContactFallbacks) {
      contacts.putIfAbsent(contact.id, () => contact);
    }
    final seen = <String>{};
    return [
      for (final contact in contacts.values)
        if (seen.add(digits(contact))) contact,
    ];
  }

  bool _usePackContacts(LatLng? gps) {
    final pack = sync.pack;
    if (pack == null) return false;
    final region = pack.region;
    if (gps == null || region == null) return true;
    final inside = region.contains(gps);
    if (inside != null) return inside;
    return const Distance().as(LengthUnit.Meter, gps, region.center) / 1000.0 <=
        50.0;
  }

  static EmergencyContactInfo? _localBpbdFor(LatLng? pos) {
    if (pos == null) return null;
    const regions = [
      (
        id: 'ct-bpbd-magelang',
        name: 'Pusdalops BPBD Kabupaten Magelang',
        phone: '0293-789999',
        lat: -7.5360,
        lng: 110.2170,
        radiusKm: 25.0,
      ),
      (
        id: 'ct-bpbd-sleman',
        name: 'Pusdalops BPBD Kabupaten Sleman',
        phone: '0821-2510-1212',
        lat: -7.7160,
        lng: 110.3550,
        radiusKm: 20.0,
      ),
      (
        id: 'ct-bpbd-yogya',
        name: 'Pusdalops BPBD DIY',
        phone: '0274-555585',
        lat: -7.7956,
        lng: 110.3695,
        radiusKm: 35.0,
      ),
      (
        id: 'ct-bpbd-jakarta',
        name: 'Pusdalops BPBD DKI Jakarta',
        phone: '112',
        lat: -6.2088,
        lng: 106.8456,
        radiusKm: 35.0,
      ),
      (
        id: 'ct-bpbd-jabar',
        name: 'Pusdalops BPBD Jawa Barat',
        phone: '022-7310952',
        lat: -6.9175,
        lng: 107.6191,
        radiusKm: 40.0,
      ),
      (
        id: 'ct-bpbd-jateng',
        name: 'Pusdalops BPBD Jawa Tengah',
        phone: '024-3519904',
        lat: -7.0051,
        lng: 110.4381,
        radiusKm: 40.0,
      ),
      (
        id: 'ct-bpbd-jatim',
        name: 'Pusdalops BPBD Jawa Timur',
        phone: '031-8550222',
        lat: -7.2575,
        lng: 112.7521,
        radiusKm: 40.0,
      ),
      (
        id: 'ct-bpbd-malang',
        name: 'Pusdalops BPBD Malang Raya',
        phone: '0341-751535',
        lat: -7.9797,
        lng: 112.6304,
        radiusKm: 35.0,
      ),
      (
        id: 'ct-bpbd-solo',
        name: 'Pusdalops BPBD Surakarta',
        phone: '0271-710999',
        lat: -7.5755,
        lng: 110.8243,
        radiusKm: 25.0,
      ),
      (
        id: 'ct-bpbd-bali',
        name: 'Pusdalops BPBD Bali',
        phone: '0361-251177',
        lat: -8.6705,
        lng: 115.2126,
        radiusKm: 45.0,
      ),
    ];

    const dist = Distance();
    ({
      String id,
      String name,
      String phone,
      double lat,
      double lng,
      double radiusKm,
    })?
    best;
    var bestKm = double.infinity;
    for (final r in regions) {
      final km = dist.as(LengthUnit.Meter, pos, LatLng(r.lat, r.lng)) / 1000.0;
      if (km <= r.radiusKm && km < bestKm) {
        best = r;
        bestKm = km;
      }
    }
    if (best == null) return null;
    return EmergencyContactInfo(
      id: best.id,
      name: best.name,
      type: 'bpbd',
      phone: best.phone,
      smsSos: false,
    );
  }

  static const _emergencyContactFallbacks = [
    EmergencyContactInfo(
      id: 'ct-darurat-112',
      name: 'Layanan Darurat Nasional',
      type: 'bpbd',
      phone: '112',
      smsSos: false,
    ),
    EmergencyContactInfo(
      id: 'ct-bnpb',
      name: 'Pusdalops BNPB',
      type: 'bpbd',
      phone: '117',
      smsSos: false,
    ),
    EmergencyContactInfo(
      id: 'ct-sar',
      name: 'Basarnas',
      type: 'sar',
      phone: '115',
      smsSos: false,
    ),
    EmergencyContactInfo(
      id: 'ct-police',
      name: 'Polri',
      type: 'police',
      phone: '110',
      smsSos: false,
    ),
    EmergencyContactInfo(
      id: 'ct-medical',
      name: 'PSC 119',
      type: 'health',
      phone: '119',
      smsSos: false,
    ),
  ];

  static const _nearbyKey = 'evac_points.nearby';
  static const double _nearbyDriftKm = 5;
  static const double _shelterReachKm = 50;

  RegionPack? _sheltersFor;
  List<Shelter>? _sheltersNearby;
  List<Shelter> _shelters = const [];
  List<Shelter>? _nearbyCache;
  bool _fetchingNearby = false;

  List<Shelter> get _nearbyPoints =>
      _nearbyCache ??= _parsePoints(store.getMap(_nearbyKey)?['items']);

  static List<Shelter> _parsePoints(Object? items) => items is List
      ? items
            .whereType<Map>()
            .map((e) => Shelter.fromJson(e.cast<String, dynamic>()))
            .toList()
      : const [];

  List<Shelter> get shelters {
    final pack = sync.pack;
    final nearby = _nearbyPoints;
    if (!identical(pack, _sheltersFor) || !identical(nearby, _sheltersNearby)) {
      _sheltersFor = pack;
      _sheltersNearby = nearby;
      _shelters = [...?pack?.shelters.where((s) => s.active), ...nearby];
    }
    return _shelters;
  }

  Future<void> refreshNearbyPoints() async {
    final from = gpsPosition;
    if (from == null || _fetchingNearby) return;
    if (sync.pack?.region?.contains(from) != false) return;
    final saved = store.getMap(_nearbyKey);
    final lat = saved?['lat'];
    final lng = saved?['lng'];
    if (lat is num &&
        lng is num &&
        _km(LatLng(lat.toDouble(), lng.toDouble()), from) < _nearbyDriftKm) {
      return;
    }
    _fetchingNearby = true;
    try {
      final body = (await api.get(
        '/api/evac-points',
        query: {
          'lat': from.latitude.toStringAsFixed(3),
          'lng': from.longitude.toStringAsFixed(3),
        },
      )).json;
      if (body is! Map) return;
      await store.setJson(_nearbyKey, {
        'lat': from.latitude,
        'lng': from.longitude,
        'items': body['items'],
      });
      _nearbyCache = _parsePoints(body['items']);
      _rebuild();
      notifyListeners();
    } on ApiException catch (e) {
      debugPrint('evacuation points unavailable: ${e.statusCode} ${e.code}');
    } finally {
      _fetchingNearby = false;
    }
  }

  List<PoskoForum> get poskoForums => sync.forums;

  Shelter? shelterById(String id) =>
      sync.pack?.shelters.where((s) => s.id == id).firstOrNull ??
      _nearbyPoints.where((s) => s.id == id).firstOrNull;

  String _updatedLabel() {
    final t = sync.statusAsOf ?? sync.lastSuccess;
    return t == null ? 'belum tersinkron' : 'Diperbarui ${formatDayClock(t)}';
  }

  double _km(LatLng a, LatLng b) =>
      const Distance().as(LengthUnit.Meter, a, b) / 1000.0;

  static const _adviceMaxAge = Duration(minutes: 30);
  static const _adviceRefreshAge = Duration(minutes: 5);
  static const double _adviceMaxDriftKm = 0.3;

  RouteOption? _freshAdvice({bool shelterOnly = false}) {
    final advice = routes.last;
    if (advice == null) return null;
    if (DateTime.now().difference(advice.fetchedAt) > _adviceMaxAge) {
      return null;
    }
    if (_km(advice.origin, userPosition) > 1.0) return null;
    return advice.options.where((option) {
      return canShowRoute(option) &&
          (!shelterOnly || option.destination.type != 'safe_point');
    }).firstOrNull;
  }

  bool canShowRoute(RouteOption option) =>
      option.destination.type != 'safe_point' || hasHazardZoneData;

  bool _fetchingAdvice = false;

  EvacProfile get evacProfile => routes.profile;

  Future<void> setEvacProfile(EvacProfile profile) async {
    if (profile == routes.profile) return;
    await routes.saveProfile(profile);
    notifyListeners();
    await refreshRouteAdvice(force: true);
  }

  Future<void> refreshRouteAdvice({bool force = false}) async {
    final from = gpsPosition;
    if (from == null || _fetchingAdvice) return;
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

  EvacPlan? localEvacuationPlan({bool shelterOnly = false}) {
    final gps = gpsPosition;
    return gps == null ? null : _planFor(null, gps, shelterOnly: shelterOnly);
  }

  EvacPlan? _planFor(
    HazardKind? kind,
    LatLng hazardCenter, {
    bool shelterOnly = false,
  }) {
    if (!hasGpsFix) return null;
    final advised = _freshAdvice(shelterOnly: shelterOnly);
    if (advised != null) return EvacPlan.fromAdvice(advised, userPosition);
    final active = shelters
        .where(
          (s) =>
              s.type != 'health' &&
              _km(userPosition, s.point) <= _shelterReachKm,
        )
        .toList();
    if (active.isEmpty) return null;
    final kindName = kind?.name;
    final routes = (sync.pack?.routes ?? const <EvacRoute>[])
        .where(
          (r) =>
              r.active &&
              r.points.length >= 2 &&
              (kindName == null || r.hazardTypes.contains(kindName)),
        )
        .toList();
    EvacPlan? best;
    double bestScore = double.infinity;
    for (final r in routes) {
      final shelter = active.where((s) => s.id == r.toShelter).firstOrNull;
      if (shelter == null) continue;
      final score = _km(userPosition, r.points.first) + r.distanceM / 1000.0;
      if (score < bestScore) {
        bestScore = score;
        best = EvacPlan.fromPack(shelter, r);
      }
    }
    if (best != null) return best;
    final away = active.where((s) => _km(s.point, hazardCenter) > 0.5).toList();
    final pool = away.isEmpty ? active : away;
    pool.sort(
      (a, b) =>
          _km(userPosition, a.point).compareTo(_km(userPosition, b.point)),
    );
    return EvacPlan.fromPack(pool.first, null);
  }

  void _rebuild() {
    final now = DateTime.now();
    final user = gpsPosition;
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
      bool dateOnly = false,
      required String scale,
      required HazardKind kind,
      required bool evacuate,
      required double radiusKm,
      String area = '',
    }) {
      final plan = evacuate ? _planFor(kind, center) : null;
      final minutes = at == null
          ? 1 << 20
          : now.difference(at).inMinutes.clamp(0, 1 << 20);
      return HazardSummary(
        name: name,
        regionLabel: regionLabel,
        coordsAndUpdated:
            '${formatCoords(center)} · ${at == null
                ? _updatedLabel()
                : dateOnly
                ? formatDay(at, now)
                : formatDayClock(at)}',
        advisoryText: advisory.isEmpty
            ? 'Ikuti arahan resmi petugas setempat.'
            : advisory,
        center: center,
        timeValue: at == null
            ? '-'
            : dateOnly
            ? formatDaysAgo(at, now)
            : formatRelativeShort(at, now),
        scaleValue: scale,
        distanceValue: _distanceFromGps(center),
        area: area,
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
        routeOption: plan?.option,
      );
    }

    void addEvent(
      String id,
      HazardSummary s,
      String status,
      bool red,
      DateTime? at,
    ) {
      final when = at ?? sync.statusAsOf ?? now;
      events.add(
        HazardEvent(
          id: id,
          summary: s,
          statusLabel: status,
          isAlertRed: red,
          timestampLabel: formatRelativeDayClock(when, now),
          occurredAt: when,
          distanceKm: user == null ? null : _km(user, s.center),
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
          dateOnly: isDateOnly(eruption?.datetime ?? v.since),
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
          kind: eq.tsunami ? HazardKind.tsunami : HazardKind.earthquake,
          area: eq.area,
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
          scale: '-',
          kind: HazardKind.landslide,
          area: gm.area,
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
          ? (a.tsunami ? HazardKind.tsunami : HazardKind.earthquake)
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

  Map<String, Map<String, dynamic>>? _storedHistory;
  String? _lastHistoryJson;

  List<HazardEvent> _mergeHistory(List<HazardEvent> current) {
    final byId = _storedHistory ??= {
      for (final e in store.getMapList('history.events')) '${e['id']}': e,
    };
    _lastHistoryJson ??= store.getString('history.events');
    for (final e in current) {
      byId[e.id] = _eventJson(e);
    }
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 60))
        .millisecondsSinceEpoch;
    byId.removeWhere((_, e) => ((e['at'] as num?) ?? 0) < cutoff);
    final kept = byId.values.toList();
    final encoded = jsonEncode(kept);
    if (encoded != _lastHistoryJson) {
      _lastHistoryJson = encoded;
      unawaited(store.setString('history.events', encoded));
    }
    final user = gpsPosition;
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
    'radius': e.summary.safeRadiusKm,
    'status': e.statusLabel,
    'red': e.isAlertRed,
    'at': e.occurredAt.millisecondsSinceEpoch,
  };

  HazardEvent? _eventFromJson(
    Map<String, dynamic> j,
    LatLng? user,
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
    final km = user == null ? null : _km(user, center);
    return HazardEvent(
      id: '${j['id']}',
      summary: HazardSummary(
        name: '${j['name'] ?? ''}',
        regionLabel: '${j['region'] ?? ''}',
        coordsAndUpdated: '${formatCoords(center)} · ${formatDayClock(when)}',
        advisoryText: cleanHtmlText('${j['advisory'] ?? ''}'),
        center: center,
        timeValue: formatRelativeShort(when, now),
        scaleValue: '${j['scale'] ?? '-'}',
        distanceValue: km == null ? '-' : formatKm(km),
        kind: kind,
        occurredMinutesAgo: now.difference(when).inMinutes.clamp(0, 1 << 20),
        safeRadiusKm: j['radius'] is num ? (j['radius'] as num).toDouble() : 0,
      ),
      statusLabel: '${j['status'] ?? ''}',
      isAlertRed: j['red'] == true,
      timestampLabel: formatRelativeDayClock(when, now),
      occurredAt: when,
      distanceKm: km,
    );
  }

  Future<void> purgeMagmaCache() async {
    for (final k in ['magma', 'magma_version', 'alerts', 'alerts_cursor']) {
      await store.remove('sync.${sync.regionSlug}.$k');
    }
    await store.remove('history.events');
    _storedHistory = null;
    _lastHistoryJson = null;
    await store.remove('magma.history');
    sync.magma = null;
    _rebuild();
    notifyListeners();
    await refresh();
  }

  Future<bool> reportSos() async {
    return sos.report();
  }

  Future<void> reportClosure({
    required LatLng point,
    required String kind,
  }) async {
    final response = await api.post(
      '/api/regions/${sync.regionSlug}/closures',
      body: {'lat': point.latitude, 'lng': point.longitude, 'kind': kind},
    );
    await _showClosure(response.json);
  }

  Future<void> voteClosure(String closureId, {required bool blocked}) async {
    final response = await api.post(
      '/api/regions/${sync.regionSlug}/closures/$closureId/votes',
      body: {'blocked': blocked},
    );
    await _showClosure(response.json);
  }

  Future<void> _showClosure(Object? body) async {
    if (body is Map && body['id'] != null) {
      await sync.putClosure(RoadClosure.fromJson(body.cast()));
      notifyListeners();
    }
    await refresh();
  }

  List<RoadClosure> get roadClosures => sync.closures;

  @override
  void dispose() {
    _timer?.cancel();
    _connectivity?.cancel();
    location.removeListener(_onLocation);
    tiles.dispose();
    baseTiles.dispose();
    vectorMaps.dispose();
    unawaited(_tileRefreshes.close());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class EvacPlan {
  EvacPlan({
    required this.point,
    required this.name,
    required this.address,
    required this.capacity,
    required this.routePoints,
    required this.distanceKm,
    required this.minutes,
    required this.note,
    this.option,
  });

  factory EvacPlan.fromPack(Shelter shelter, EvacRoute? route) {
    return EvacPlan(
      point: shelter.point,
      name: shelter.name,
      address: shelter.address,
      capacity: shelter.capacity,
      routePoints: route?.points ?? const [],
      distanceKm: route == null ? null : route.distanceM / 1000,
      minutes: route != null && route.estWalkMin > 0 ? route.estWalkMin : null,
      option: route == null
          ? null
          : RouteOption(
              rank: 1,
              destination: RouteDestination(
                id: shelter.id,
                name: shelter.name,
                type: shelter.type,
                address: shelter.address,
                point: shelter.point,
                capacity: shelter.capacity,
                needs: shelter.needs,
                elevationM: null,
                forumId: '',
              ),
              distanceM: route.distanceM,
              durationS: route.estWalkMin * 60,
              avoidsHazards: false,
              reasons: const [],
              warnings: const [],
              points: route.points,
            ),
      note: [
        if (shelter.description.toLowerCase().contains('belum diverifikasi'))
          'Titik usulan OpenStreetMap, belum diverifikasi petugas.',
        route == null
            ? 'Belum ada rute jalan ke tempat ini.'
            : (route.notes.isEmpty ? route.name : route.notes),
      ].join(' '),
    );
  }

  factory EvacPlan.fromAdvice(RouteOption option, LatLng user) {
    final d = option.destination;
    final note = [
      ...option.warnings,
      ...option.reasons,
    ].where((t) => t.isNotEmpty).take(2).join(' ');
    return EvacPlan(
      point: d.point,
      name: d.name,
      address: d.address,
      capacity: d.capacity,
      routePoints: [user, ...option.points],
      distanceKm: option.distanceM / 1000.0,
      minutes: (option.durationS / 60).ceil(),
      note: note.isEmpty ? 'Rute disarankan server.' : note,
      option: option,
    );
  }

  final LatLng point;
  final String name;
  final String address;
  final int capacity;
  final List<LatLng> routePoints;
  final double? distanceKm;
  final int? minutes;
  final String note;
  final RouteOption? option;

  String get timeLabel => minutes == null ? '-' : '$minutes mnt';

  String get distanceLabel {
    final distance = distanceKm;
    return distance == null ? '-' : formatKm(distance);
  }

  String get capacityLabel => capacity > 0 ? '$capacity slot' : '-';

  String get addressLabel => address.isEmpty ? name : '$name - $address';

  String get noteLabel => note;
}
