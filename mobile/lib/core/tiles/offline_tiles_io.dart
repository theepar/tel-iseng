import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../storage/local_store.dart';
import 'offline_tiles.dart';

OfflineTiles create({
  required String regionSlug,
  required String apiBaseUrl,
  required LocalStore store,
}) => IoOfflineTiles(
  regionSlug: regionSlug,
  apiBaseUrl: apiBaseUrl,
  store: store,
);

class IoOfflineTiles extends OfflineTiles {
  IoOfflineTiles({
    required this.regionSlug,
    required this.apiBaseUrl,
    required this.store,
    this.directory,
    http.Client? client,
    this.bundle,
  }) : _client = client ?? http.Client();

  final String regionSlug;
  final String apiBaseUrl;
  final LocalStore store;
  final http.Client _client;
  String? directory;
  final AssetBundle? bundle;

  static const int cacheBytes = 300 * 1024 * 1024;
  static const Duration _idleTimeout = Duration(seconds: 60);

  Database? _db;
  int _minZoom = 0;
  int _maxZoom = 0;
  int _installedBytes = 0;
  OfflineTilesState _state = OfflineTilesState.none;
  double? _progress;
  bool _downloading = false;

  String get _k => 'tiles.$regionSlug';
  String get _file => '$directory/$regionSlug.mbtiles';
  String get _part => '$_file.part';

  @override
  OfflineTilesState get state => _state;

  @override
  double? get progress => _progress;

  @override
  int get installedBytes => _installedBytes;

  @override
  Future<void> init() async {
    if (directory == null) {
      final support = await getApplicationSupportDirectory();
      directory = '${support.path}/tiles';
      BuiltInMapCachingProvider.getOrCreateInstance(
        cacheDirectory: '${support.path}/map_cache',
        maxCacheSize: cacheBytes,
      );
    }
    await Directory(directory!).create(recursive: true);
    await _installBundled();
    _open();
    if (_db == null && File(_part).existsSync()) {
      _state = OfflineTilesState.paused;
    }
    notifyListeners();
  }

  /// Copies the map shipped in the APK, if any, because sqlite cannot open an
  /// asset directly. A newer map from the server still replaces it.
  Future<void> _installBundled() async {
    if (File(_file).existsSync()) return;
    try {
      final data = await (bundle ?? rootBundle).load(
        'assets/tiles/$regionSlug.mbtiles',
      );
      final temp = File('$_file.bundled');
      await temp.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      _verify(temp.path);
      await temp.rename(_file);
    } on Object catch (e) {
      debugPrint('no bundled map installed: $e');
    }
  }

  void _open() {
    _db?.close();
    _db = null;
    final file = File(_file);
    if (!file.existsSync()) {
      _state = OfflineTilesState.none;
      _installedBytes = 0;
      return;
    }
    try {
      final db = sqlite3.open(_file, mode: OpenMode.readOnly);
      final range = db.select(
        'SELECT MIN(zoom_level) AS lo, MAX(zoom_level) AS hi FROM tiles',
      );
      _minZoom = (range.first['lo'] as int?) ?? 0;
      _maxZoom = (range.first['hi'] as int?) ?? -1;
      _db = db;
      _installedBytes = file.lengthSync();
      _state = OfflineTilesState.ready;
    } on Object catch (e) {
      debugPrint('offline tiles unreadable, removing: $e');
      file.deleteSync();
      store.remove('$_k.installed');
      _state = OfflineTilesState.none;
    }
  }

  Uint8List? tile(int z, int x, int y) {
    final db = _db;
    if (db == null || z < _minZoom || z > _maxZoom) return null;
    try {
      final rows = db.select(
        'SELECT tile_data FROM tiles WHERE zoom_level = ? AND tile_column = ? AND tile_row = ? LIMIT 1',
        [z, x, (1 << z) - 1 - y],
      );
      if (rows.isEmpty) return null;
      final data = rows.first['tile_data'];
      return data is Uint8List ? data : null;
    } on Object catch (e) {
      debugPrint('offline tile read failed: $e');
      return null;
    }
  }

  @override
  TileProvider provider() => _RegionTileProvider(this);

  @override
  Future<void> ensure(Map<String, dynamic>? tilesInfo) async {
    if (tilesInfo == null || _downloading || directory == null) return;
    final version = '${tilesInfo['version'] ?? ''}';
    final url = '${tilesInfo['url'] ?? ''}';
    final size = (tilesInfo['size_bytes'] as num?)?.toInt() ?? 0;
    if (version.isEmpty || url.isEmpty || size <= 0) return;
    if (_db != null && store.getString('$_k.installed') == version) return;
    _downloading = true;
    try {
      await _download(Uri.parse(apiBaseUrl).resolve(url), version, size);
    } on Object catch (e) {
      debugPrint('offline tiles download paused: $e');
      _state = _db != null ? OfflineTilesState.ready : OfflineTilesState.paused;
    } finally {
      _downloading = false;
      _progress = null;
      notifyListeners();
    }
  }

  Future<void> _download(Uri uri, String version, int size) async {
    final part = File(_part);
    if (store.getString('$_k.part') != version && part.existsSync()) {
      part.deleteSync();
    }
    await store.setString('$_k.part', version);
    var have = part.existsSync() ? part.lengthSync() : 0;
    if (have > size) {
      part.deleteSync();
      have = 0;
    }
    if (_db == null) _state = OfflineTilesState.downloading;
    _progress = have / size;
    notifyListeners();

    if (have < size) {
      final request = http.Request('GET', uri);
      if (have > 0) request.headers['Range'] = 'bytes=$have-';
      final response = await _client.send(request).timeout(_idleTimeout);
      if (response.statusCode == 416) {
        await response.stream.drain<void>();
        part.deleteSync();
        throw const HttpException('range not satisfiable');
      }
      if (response.statusCode != 200 && response.statusCode != 206) {
        await response.stream.drain<void>();
        throw HttpException('tiles download failed: ${response.statusCode}');
      }
      if (response.statusCode == 200) have = 0;
      final sink = part.openWrite(
        mode: have == 0 ? FileMode.write : FileMode.append,
      );
      var lastNotify = DateTime.now();
      try {
        await for (final chunk in response.stream.timeout(_idleTimeout)) {
          sink.add(chunk);
          have += chunk.length;
          final now = DateTime.now();
          if (now.difference(lastNotify).inMilliseconds > 400) {
            lastNotify = now;
            _progress = (have / size).clamp(0.0, 1.0);
            notifyListeners();
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
    }

    final length = part.lengthSync();
    if (length != size) {
      if (length > size) part.deleteSync();
      throw HttpException('incomplete tiles file: $length of $size bytes');
    }
    _verify(part.path);
    _db?.close();
    _db = null;
    final target = File(_file);
    if (target.existsSync()) target.deleteSync();
    part.renameSync(_file);
    await store.setString('$_k.installed', version);
    await store.remove('$_k.part');
    _open();
  }

  void _verify(String path) {
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      final format = db.select(
        "SELECT value FROM metadata WHERE name = 'format'",
      );
      final count =
          db.select('SELECT COUNT(*) AS n FROM tiles').first['n'] as int;
      if (count == 0 || (format.isNotEmpty && format.first['value'] != 'png')) {
        throw const FormatException('not a png MBTiles file');
      }
    } on Object {
      File(path).deleteSync();
      rethrow;
    } finally {
      db.close();
    }
  }

  @override
  Future<void> remove() async {
    _db?.close();
    _db = null;
    for (final path in [_file, _part]) {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    }
    await store.remove('$_k.installed');
    await store.remove('$_k.part');
    _state = OfflineTilesState.none;
    _installedBytes = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _db?.close();
    _client.close();
    super.dispose();
  }
}

class _RegionTileProvider extends TileProvider {
  _RegionTileProvider(this._owner);

  final IoOfflineTiles _owner;
  late final NetworkTileProvider _network = NetworkTileProvider(
    headers: headers,
  );

  @override
  bool get supportsCancelLoading => true;

  @override
  ImageProvider getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) {
    final bytes = _owner.tile(coordinates.z, coordinates.x, coordinates.y);
    if (bytes != null) return MemoryImage(bytes);
    return _network.getImageWithCancelLoadingSupport(
      coordinates,
      options,
      cancelLoading,
    );
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final bytes = _owner.tile(coordinates.z, coordinates.x, coordinates.y);
    if (bytes != null) return MemoryImage(bytes);
    return _network.getImage(coordinates, options);
  }

  @override
  void dispose() {
    _network.dispose();
    super.dispose();
  }
}
