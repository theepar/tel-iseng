import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../storage/local_store.dart';
import 'offline_tiles.dart';
import 'stacked_tile_provider.dart';
import 'tile_policy.dart';

OfflineTiles create({
  required String regionSlug,
  required String apiBaseUrl,
  required LocalStore store,
  TilePolicy? policy,
  String format = 'png',
}) => IoOfflineTiles(
  regionSlug: regionSlug,
  apiBaseUrl: apiBaseUrl,
  store: store,
  policy: policy,
  format: format,
);

class IoOfflineTiles extends OfflineTiles {
  IoOfflineTiles({
    required this.regionSlug,
    required this.apiBaseUrl,
    required this.store,
    this.directory,
    http.Client? client,
    this.bundle,
    this.format = 'png',
    TilePolicy? policy,
  }) : _client = client ?? http.Client(),
       _policy = policy ?? TilePolicy(store);

  final String regionSlug;
  final String apiBaseUrl;
  final LocalStore store;
  final http.Client _client;
  final TilePolicy _policy;
  String? directory;
  final AssetBundle? bundle;
  final String format;

  static const int cacheBytes = 300 * 1024 * 1024;
  static const Duration _idleTimeout = Duration(seconds: 60);

  Database? _db;
  int _minZoom = 0;
  int _maxZoom = 0;
  int _installedBytes = 0;
  DateTime? _updatedAt;
  int _revision = 0;
  OfflineTilesState _state = OfflineTilesState.none;
  TileHold _hold = TileHold.none;
  double? _progress;
  bool _downloading = false;
  bool _disposed = false;

  String get _k => 'tiles.$regionSlug';
  String get _file => '$directory/$regionSlug.mbtiles';
  String get _part => '$_file.part';

  @override
  OfflineTilesState get state => _state;

  @override
  TileHold get hold => _hold;

  @override
  double? get progress => _progress;

  @override
  int get installedBytes => _installedBytes;

  @override
  DateTime? get updatedAt => _updatedAt;

  @override
  int get revision => _revision;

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

  Future<void> _installBundled() async {
    if (format != 'png' || File(_file).existsSync()) return;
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
      _updatedAt = null;
      return;
    }
    try {
      final db = sqlite3.open(_file, mode: OpenMode.readOnly);
      _db = db;
      if (format == 'pbf') {
        final metadata = {
          for (final row in db.select('SELECT name, value FROM metadata'))
            row['name']: row['value'],
        };
        if (metadata['format'] != format) {
          throw FormatException('not a $format MBTiles file');
        }
        _minZoom = int.parse('${metadata['minzoom']}');
        _maxZoom = int.parse('${metadata['maxzoom']}');
      } else {
        final range = db.select(
          'SELECT MIN(zoom_level) AS lo, MAX(zoom_level) AS hi FROM tiles',
        );
        _minZoom = (range.first['lo'] as int?) ?? 0;
        _maxZoom = (range.first['hi'] as int?) ?? -1;
      }
      _installedBytes = file.lengthSync();
      _updatedAt = file.lastModifiedSync();
      _state = OfflineTilesState.ready;
      _revision++;
    } on Object catch (e) {
      debugPrint('offline tiles unreadable, removing: $e');
      _db?.close();
      _db = null;
      file.deleteSync();
      store.remove('$_k.installed');
      _state = OfflineTilesState.none;
      _installedBytes = 0;
      _updatedAt = null;
    }
  }

  @override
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
      if (data is! Uint8List) return null;
      if (format == 'pbf' &&
          data.length > 1 &&
          data[0] == 0x1f &&
          data[1] == 0x8b) {
        return Uint8List.fromList(gzip.decode(data));
      }
      return data;
    } on Object catch (e) {
      debugPrint('offline tile read failed: $e');
      return null;
    }
  }

  @override
  TileProvider provider() => StackedTileProvider([this]);

  @override
  Future<void> ensure(
    Map<String, dynamic>? tilesInfo, {
    bool force = false,
  }) async {
    if (_disposed || tilesInfo == null || _downloading || directory == null) {
      return;
    }
    final version = '${tilesInfo['version'] ?? ''}';
    final url = Uri.tryParse('${tilesInfo['url'] ?? ''}');
    final size = (tilesInfo['size_bytes'] as num?)?.toInt() ?? 0;
    if (version.isEmpty ||
        size <= 0 ||
        url == null ||
        url.hasScheme ||
        url.hasAuthority ||
        url.path != '/tiles/$regionSlug.mbtiles') {
      return;
    }
    if (_db != null && store.getString('$_k.installed') == version) {
      _hold = TileHold.none;
      return;
    }
    _downloading = true;
    try {
      _hold = force
          ? TileHold.none
          : await _policy.check(_missing(version, size));
      if (_disposed || _hold != TileHold.none) return;
      final uri = Uri.parse(apiBaseUrl)
          .resolveUri(url)
          .replace(queryParameters: {'v': version});
      await _download(uri, version, size);
    } on Object catch (e) {
      debugPrint('offline tiles download paused: $e');
      _state = OfflineTilesState.paused;
    } finally {
      _downloading = false;
      _progress = null;
      if (!_disposed) notifyListeners();
    }
  }

  int _missing(String version, int size) {
    final part = File(_part);
    if (store.getString('$_k.part') != version || !part.existsSync()) {
      return size;
    }
    return size - part.lengthSync().clamp(0, size);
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
    if (_disposed) return;
    _state = OfflineTilesState.downloading;
    _progress = have / size;
    notifyListeners();

    if (have < size) {
      final request = http.Request('GET', uri);
      request.followRedirects = false;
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
      if (response.statusCode == 206 &&
          response.headers['content-range'] !=
              'bytes $have-${size - 1}/$size') {
        await response.stream.drain<void>();
        if (part.existsSync()) part.deleteSync();
        throw const HttpException('unexpected tile content range');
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
            if (!_disposed) notifyListeners();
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
    if (_disposed) return;
    _verify(part.path);
    _db?.close();
    _db = null;
    try {
      part.renameSync(_file);
    } finally {
      _open();
    }
    if (_db != null) await store.setString('$_k.installed', version);
    await store.remove('$_k.part');
  }

  void _verify(String path) {
    try {
      final db = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final metadata = db.select(
          "SELECT value FROM metadata WHERE name = 'format'",
        );
        final tile = db.select('SELECT 1 FROM tiles LIMIT 1');
        if (tile.isEmpty ||
            metadata.isEmpty ||
            metadata.first['value'] != format) {
          throw FormatException('not a $format MBTiles file');
        }
      } finally {
        db.close();
      }
    } on Object {
      File(path).deleteSync();
      rethrow;
    }
  }

  @override
  Future<void> remove() async {
    if (_downloading || _disposed || directory == null) return;
    _db?.close();
    _db = null;
    for (final path in [_file, _part]) {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    }
    await store.remove('$_k.installed');
    await store.remove('$_k.part');
    _state = OfflineTilesState.none;
    _hold = TileHold.none;
    _installedBytes = 0;
    _revision++;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _db?.close();
    _db = null;
    _client.close();
    super.dispose();
  }
}
