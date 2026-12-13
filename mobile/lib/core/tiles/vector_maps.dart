import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart' as vector;

import '../config.dart';
import '../network/api_client.dart';
import '../storage/local_store.dart';
import 'offline_tiles.dart';
import 'tile_policy.dart';

class VectorPack {
  VectorPack(this.info, this.tiles);

  final Map<String, dynamic> info;
  final OfflineTiles tiles;

  String get slug => info['slug'] as String;
  String get name => info['name'] as String;
  int get size => info['size_bytes'] as int;
  int get minZoom => info['min_zoom'] as int;
  int get maxZoom => info['max_zoom'] as int;

  DateTime? get updatedAt {
    final local = tiles.updatedAt;
    if (local != null) return local;
    final ver = info['version'];
    if (ver is String && ver.contains('-')) {
      final ns = int.tryParse(ver.split('-').first, radix: 16);
      if (ns != null && ns > 0) {
        return DateTime.fromMicrosecondsSinceEpoch(ns ~/ 1000);
      }
    }
    return null;
  }
}

class VectorMaps extends ChangeNotifier {
  VectorMaps(this._store, this._api, this._policy, {this.enabled = true});

  static const _catalogKey = 'maps.vector.catalog';
  static const _queueKey = 'maps.vector.queue';

  final LocalStore _store;
  final ApiClient _api;
  final TilePolicy _policy;
  final bool enabled;
  final _http = http.Client();
  final _packs = <String, VectorPack>{};
  final _queue = <String>[];
  final _sessionCellularApproval = <String>{};
  final layer = ValueNotifier(0);

  String? _version;
  String? _active;
  bool _online = true;
  bool _streaming = false;
  bool _retired = false;
  bool _fetched = false;
  bool _closed = false;
  Future<void>? _refreshing;

  bool get canDownload => !kIsWeb && _streaming && _online;
  bool get isVisible =>
      _version != null &&
      (!_retired || _packs.values.any((pack) => pack.tiles.installedBytes > 0));
  Iterable<VectorPack> get packs => _packs.values;
  String? get version => _version;
  bool get live => _online && _streaming;
  int position(VectorPack pack) => _queue.indexOf(pack.slug) + 1;
  bool active(VectorPack pack) => _active == pack.slug;

  Future<void> refresh(bool online) {
    if (!enabled || _closed) return Future.value();
    if (_online != online) {
      _online = online;
      layer.value++;
      notifyListeners();
    }
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<void> _refresh() async {
    if (!_fetched) {
      _fetched = true;
      final savedQueue = _store.getJson(_queueKey);
      if (savedQueue is List) _queue.addAll(savedQueue.whereType<String>());
      await _update(_store.getMap(_catalogKey));
    }
    if (!_online || _closed) return;
    try {
      final response = await _api.get('/tiles/vector.json');
      if (_closed) return;
      final data = response.json;
      if (data is Map<String, dynamic>) {
        final previous = _streaming;
        _streaming = true;
        _retired = false;
        await _update(data);
        if (_closed) return;
        if (previous != _streaming) layer.value++;
        await _store.setJson(_catalogKey, data);
      }
    } on ApiException catch (error) {
      if (!_closed && (error.statusCode == 404 || _streaming)) {
        _retired = error.statusCode == 404;
        _streaming = false;
        layer.value++;
      }
    }
    if (_closed) return;
    notifyListeners();
    unawaited(_drain());
  }

  Future<void> _update(Map<String, dynamic>? data) async {
    final version = data?['version'];
    if (version is! String || !RegExp(r'^[a-f0-9-]{1,60}$').hasMatch(version)) {
      return;
    }
    final changed = version != _version;
    _version = version;
    final entries = data?['packs'];
    if (!kIsWeb && entries is List) {
      for (final info in entries.whereType<Map<String, dynamic>>()) {
        final slug = info['slug'];
        if (slug is! String ||
            !RegExp(r'^vector-[a-z][a-z-]{1,40}$').hasMatch(slug) ||
            info['name'] is! String ||
            info['size_bytes'] is! int ||
            (info['size_bytes'] as int) <= 0 ||
            info['version'] is! String ||
            info['url'] != '/tiles/$slug.mbtiles' ||
            info['min_zoom'] is! int ||
            info['max_zoom'] is! int) {
          continue;
        }
        final previous = _packs[slug];
        if (previous != null) {
          _packs[slug] = VectorPack(info, previous.tiles);
          continue;
        }
        final tiles = createOfflineTiles(
          regionSlug: slug,
          apiBaseUrl: AppConfig.apiBaseUrl,
          store: _store,
          policy: _policy,
          format: 'pbf',
        );
        _packs[slug] = VectorPack(info, tiles);
        tiles.addListener(() {
          if (!_closed) notifyListeners();
        });
        try {
          await tiles.init();
        } on Exception catch (error) {
          debugPrint('Vector pack initialization failed: $error');
        }
        if (_closed) return;
      }
    }
    if (changed) layer.value++;
  }

  Future<void> enqueue(VectorPack pack) async {
    if (!_queue.contains(pack.slug)) {
      _queue.add(pack.slug);
      await _saveQueue();
    }
    await _drain();
  }

  Future<void> approveCellular(VectorPack pack) async {
    _sessionCellularApproval.add(pack.slug);
    await enqueue(pack);
  }

  Future<void> prioritize(VectorPack pack) async {
    final index = _queue.indexOf(pack.slug);
    final firstWaiting = _active == null ? 0 : 1;
    if (index <= firstWaiting) return;
    _queue.removeAt(index);
    _queue.insert(firstWaiting, pack.slug);
    await _saveQueue();
    await _drain();
  }

  Future<void> remove(VectorPack pack) async {
    if (active(pack)) return;
    _queue.remove(pack.slug);
    _sessionCellularApproval.remove(pack.slug);
    await _saveQueue();
    await pack.tiles.remove();
    if (_closed) return;
    layer.value++;
    unawaited(_drain());
  }

  Future<void> _saveQueue() async {
    await _store.setJson(_queueKey, _queue);
    if (!_closed) notifyListeners();
  }

  Future<void> retryQueue() => _drain();

  Future<void> _drain() async {
    if (_active != null || !canDownload || _closed) return;
    while (_queue.isNotEmpty && canDownload && !_closed) {
      final slug = _queue.first;
      final pack = _packs[slug];
      if (pack == null) {
        _queue.removeAt(0);
        await _saveQueue();
        continue;
      }
      _active = slug;
      try {
        await pack.tiles.ensure(
          pack.info,
          force: _sessionCellularApproval.contains(slug),
        );
        if (_closed) return;
        if (pack.tiles.state != OfflineTilesState.ready ||
            pack.tiles.hold != TileHold.none) {
          return;
        }
        _queue.removeAt(0);
        _sessionCellularApproval.remove(slug);
        layer.value++;
        await _saveQueue();
      } finally {
        _active = null;
        if (!_closed) notifyListeners();
      }
    }
  }

  int maxZoomNear(LatLng center) {
    if (live) return 14;
    final base = _packs['vector-indonesia'];
    if (base == null || base.tiles.installedBytes == 0) return 14;
    const count = 1 << 10;
    final latitude = center.latitude.clamp(-85.05, 85.05) * math.pi / 180;
    final sin = math.sin(latitude);
    final x = ((center.longitude + 180) / 360 * count).floor() % count;
    final y =
        ((1 - math.log((1 + sin) / (1 - sin)) / (2 * math.pi)) / 2 * count)
            .floor();
    return _packs.values.any(
          (pack) => pack.minZoom == 10 && pack.tiles.tile(10, x, y) != null,
        )
        ? 14
        : 9;
  }

  vector.VectorTileProvider provider(int maxZoom) =>
      _VectorProvider(this, maxZoom);

  Future<Uint8List> _provide(vector.TileIdentity tile) async {
    for (final pack in _packs.values) {
      final bytes = pack.tiles.tile(tile.z, tile.x, tile.y);
      if (bytes != null) return bytes;
    }
    if (live) {
      try {
        final uri = Uri.parse(AppConfig.apiBaseUrl).replace(
          path: '/tiles/vector/${tile.z}/${tile.x}/${tile.y}.pbf',
          queryParameters: {'v': _version!},
        );
        final response = await _http
            .get(uri)
            .timeout(const Duration(seconds: 6));
        if (response.statusCode == 200) return response.bodyBytes;
        if (response.statusCode == 204) throw _missingTile();
      } on TimeoutException {
        throw _missingTile();
      } on http.ClientException {
        throw _missingTile();
      }
    }
    throw _missingTile();
  }

  vector.ProviderException _missingTile() => vector.ProviderException(
    message: 'Vector tile unavailable',
    statusCode: 204,
    retryable: vector.Retryable.none,
  );

  @override
  void dispose() {
    _closed = true;
    for (final pack in _packs.values) {
      pack.tiles.dispose();
    }
    layer.dispose();
    _http.close();
    super.dispose();
  }
}

class _VectorProvider extends vector.VectorTileProvider {
  _VectorProvider(this.maps, this.maximumZoom);

  final VectorMaps maps;
  @override
  final int maximumZoom;
  @override
  int get minimumZoom => 0;
  @override
  vector.TileOffset get tileOffset => vector.TileOffset.DEFAULT;
  @override
  Future<Uint8List> provide(vector.TileIdentity tile) => maps._provide(tile);
}
