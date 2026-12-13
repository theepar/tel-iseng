import 'package:flutter/foundation.dart';

import '../network/api_client.dart';
import '../config.dart';
import '../models/models.dart';
import '../storage/local_store.dart';
import 'alert_verifier.dart';

class SyncResult {
  const SyncResult({
    this.changed = false,
    this.newAlerts = const [],
    this.error,
  });

  final bool changed;
  final List<Alert> newAlerts;
  final ApiException? error;
}

class SyncService {
  SyncService(
    this._api,
    this._store, {
    this.regionSlug = AppConfig.defaultRegionSlug,
    RegionPack? bundledPack,
  }) {
    _load();
    pack ??= bundledPack;
  }

  final ApiClient _api;
  final LocalStore _store;
  final String regionSlug;

  static const _pinnedAlertKey = String.fromEnvironment('ALERT_PUBLIC_KEY');
  static const _maxPages = 8;

  RegionPack? pack;
  HazardStatus? magma;
  final Map<String, Alert> _alerts = {};
  final Map<String, RoadClosure> _closures = {};
  final Map<String, PoskoForum> _forums = {};
  Map<String, dynamic>? tiles;
  Map<String, dynamic>? baseTiles;
  DateTime? lastSuccess;

  DateTime? get statusAsOf {
    final status = magma;
    if (status == null) return null;
    final fetched = status.fetchedAt;
    final seen = lastSuccess;
    if (status.stale || seen == null) return fetched;
    return fetched == null || seen.isAfter(fetched) ? seen : fetched;
  }

  List<Alert> get alerts =>
      _alerts.values.toList()..sort((a, b) => b.ts.compareTo(a.ts));
  List<RoadClosure> get closures {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return _closures.values
        .where((c) => c.expiresAt == 0 || c.expiresAt > now)
        .toList();
  }

  List<PoskoForum> get forums =>
      _forums.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  String get _k => 'sync.$regionSlug';

  void _load() {
    final p = _store.getMap('$_k.pack');
    if (p != null) pack = RegionPack.fromJson(p);
    final m = _store.getMap('$_k.magma');
    if (m != null) magma = HazardStatus.fromJson(m);
    for (final a in _store.getMapList('$_k.alerts')) {
      final alert = Alert.fromPayload((a['seq'] as num?)?.toInt() ?? 0, a);
      _alerts[alert.id] = alert;
    }
    for (final c in _store.getMapList('$_k.closures')) {
      final closure = RoadClosure.fromJson(c);
      _closures[closure.id] = closure;
    }
    for (final f in _store.getMapList('$_k.forums')) {
      final forum = PoskoForum.fromJson(f);
      _forums[forum.id] = forum;
    }
    tiles = _store.getMap('$_k.tiles');
    baseTiles = _store.getMap('$_k.base_tiles');
    final last = _store.getInt('$_k.last_success');
    if (last > 0) {
      lastSuccess = DateTime.fromMillisecondsSinceEpoch(last * 1000);
    }
  }

  Future<AlertVerifier?> _verifier() async {
    var key = _pinnedAlertKey.isNotEmpty
        ? _pinnedAlertKey
        : _store.getString('alert_public_key');
    if (key == null || key.isEmpty) {
      final res = await _api.get('/api/alerts/public-key', signed: false);
      final j = res.json;
      key = j is Map && j['public_key'] is String
          ? j['public_key'] as String
          : null;
      if (key == null) return null;
      await _store.setString('alert_public_key', key);
    }
    try {
      return AlertVerifier(key);
    } on FormatException {
      return null;
    }
  }

  Future<SyncResult> sync() async {
    var changed = false;
    final fresh = <Alert>[];
    try {
      final savedAlertCursor = _store.getInt('$_k.alerts_cursor');
      await _store.reload();
      if (_store.getInt('$_k.alerts_cursor') > savedAlertCursor) {
        _load();
        changed = true;
      }
      for (var page = 0; page < _maxPages; page++) {
        final query = {
          'pack': _store.getString('$_k.pack_version') ?? '',
          'tiles': _store.getString('$_k.tiles_version') ?? '',
          'base_tiles': _store.getString('$_k.base_tiles_version') ?? '',
          'magma': _store.getString('$_k.magma_version') ?? '',
          'alerts': '${_store.getInt('$_k.alerts_cursor')}',
          'closures': '${_store.getInt('$_k.closures_cursor')}',
          'forums': '${_store.getInt('$_k.forums_cursor')}',
        };
        final res = await _api.get(
          '/api/regions/$regionSlug/sync',
          query: query,
          signed: false,
        );
        final body = res.json;
        if (body is! Map) break;
        final j = body.cast<String, dynamic>();
        var more = false;

        if (j['pack'] is Map) {
          final raw = (j['pack'] as Map).cast<String, dynamic>();
          if (raw['region'] != null) {
            pack = RegionPack.fromJson(raw);
            await _store.setJson('$_k.pack', raw);
            await _store.setString('$_k.pack_version', pack!.dataVersion);
            changed = true;
          }
        }
        if (j['tiles'] is Map) {
          tiles = (j['tiles'] as Map).cast<String, dynamic>();
          await _store.setJson('$_k.tiles', tiles);
          await _store.setString(
            '$_k.tiles_version',
            '${tiles!['version'] ?? ''}',
          );
          changed = true;
        }
        if (j['base_tiles'] is Map) {
          baseTiles = (j['base_tiles'] as Map).cast<String, dynamic>();
          await _store.setJson('$_k.base_tiles', baseTiles);
          await _store.setString(
            '$_k.base_tiles_version',
            '${baseTiles!['version'] ?? ''}',
          );
          changed = true;
        }
        if (j['magma'] is Map) {
          final m = (j['magma'] as Map).cast<String, dynamic>();
          if (m['status'] is Map) {
            final status = (m['status'] as Map).cast<String, dynamic>();
            magma = HazardStatus.fromJson(status);
            await _store.setJson('$_k.magma', status);
            await _store.setString(
              '$_k.magma_version',
              '${m['version'] ?? ''}',
            );
            changed = true;
          }
        }
        if (j['alerts'] is Map) {
          final a = (j['alerts'] as Map).cast<String, dynamic>();
          final verifier = await _verifier();
          if (verifier != null) {
            var accepted = 0;
            for (final item
                in ((a['items'] as List?) ?? const []).whereType<Map>()) {
              final alert = await verifier.verify(item.cast<String, dynamic>());
              if (alert == null) {
                debugPrint('alert signature rejected');
                continue;
              }
              accepted++;
              if (!_alerts.containsKey(alert.id)) fresh.add(alert);
              _alerts[alert.id] = alert;
            }
            final cursor = (a['cursor'] as num?)?.toInt() ?? 0;
            final cursorChanged = cursor != _store.getInt('$_k.alerts_cursor');
            if (accepted > 0 || cursorChanged) {
              await _saveAlerts();
              if (cursorChanged) {
                await _store.setInt('$_k.alerts_cursor', cursor);
              }
              changed = true;
            }
            more = more || a['more'] == true;
          }
        }
        if (j['closures'] is Map) {
          final d = Delta<RoadClosure>.fromJson(
            (j['closures'] as Map).cast(),
            RoadClosure.fromJson,
          );
          if (_apply(_closures, d, (c) => c.id)) {
            changed = true;
            await _store.setJson('$_k.closures', [
              for (final c in _closures.values) _closureJson(c),
            ]);
          }
          if (d.cursor != _store.getInt('$_k.closures_cursor')) {
            await _store.setInt('$_k.closures_cursor', d.cursor);
          }
          more = more || d.more;
        }
        if (j['forums'] is Map) {
          final d = Delta<PoskoForum>.fromJson(
            (j['forums'] as Map).cast(),
            PoskoForum.fromJson,
          );
          if (_apply(_forums, d, (f) => f.id)) {
            changed = true;
            await _store.setJson('$_k.forums', [
              for (final f in _forums.values) _forumJson(f),
            ]);
          }
          if (d.cursor != _store.getInt('$_k.forums_cursor')) {
            await _store.setInt('$_k.forums_cursor', d.cursor);
          }
          more = more || d.more;
        }
        if (!more) break;
      }
      _pruneAlerts();
      lastSuccess = DateTime.now();
      await _store.setInt(
        '$_k.last_success',
        lastSuccess!.millisecondsSinceEpoch ~/ 1000,
      );
      return SyncResult(changed: changed || fresh.isNotEmpty, newAlerts: fresh);
    } on ApiException catch (e) {
      return SyncResult(changed: changed, newAlerts: fresh, error: e);
    }
  }

  bool _apply<T>(Map<String, T> target, Delta<T> d, String Function(T) id) {
    if (d.reset) target.clear();
    for (final r in d.removed) {
      target.remove(r);
    }
    for (final item in d.items) {
      target[id(item)] = item;
    }
    return d.reset || d.removed.isNotEmpty || d.items.isNotEmpty;
  }

  void _pruneAlerts() {
    final cutoff =
        DateTime.now().millisecondsSinceEpoch ~/ 1000 - 30 * 24 * 3600;
    _alerts.removeWhere((_, a) => a.ts < cutoff);
  }

  Future<void> _saveAlerts() => _store.setJson('$_k.alerts', [
    for (final a in _alerts.values)
      {
        'seq': a.seq,
        'id': a.id,
        'kind': a.kind,
        'ts': a.ts,
        'exp': a.exp,
        'code': a.code,
        'name': a.name,
        'from': a.from,
        'to': a.to,
        'radius_km': a.radiusKm,
        'mag': a.magnitude,
        'tsunami': a.tsunami,
        'lat': a.point?.latitude,
        'lng': a.point?.longitude,
        'src': a.source,
      },
  ]);

  Future<void> putClosure(RoadClosure closure) async {
    if (closure.state == 'open') {
      _closures.remove(closure.id);
    } else {
      _closures[closure.id] = closure;
    }
    await _store.setJson('$_k.closures', [
      for (final c in _closures.values) _closureJson(c),
    ]);
  }

  Map<String, dynamic> _closureJson(RoadClosure c) => {
    'id': c.id,
    'kind': c.kind,
    'lat': c.point.latitude,
    'lng': c.point.longitude,
    'state': c.state,
    'confirmations': c.confirmations,
    'clears': c.clears,
    'level': c.level,
    'created_at': c.createdAt,
    'updated_at': c.updatedAt,
    'expires_at': c.expiresAt,
  };

  Map<String, dynamic> _forumJson(PoskoForum f) => {
    'id': f.id,
    'posko_id': f.poskoId,
    'name': f.name,
    'address': f.address,
    'description': f.description,
    'needs': f.needs,
    'lat': f.point.latitude,
    'lng': f.point.longitude,
    'status': f.status,
    'message_count': f.messageCount,
    'updated_at': f.updatedAt,
  };

  Future<int?> sosCountLast24h() async {
    try {
      final j = (await _api.get(
        '/api/regions/$regionSlug/sos-summary',
        signed: false,
      )).json;
      return j is Map ? (j['received_last_24h'] as num?)?.toInt() : null;
    } on ApiException {
      return null;
    }
  }
}
