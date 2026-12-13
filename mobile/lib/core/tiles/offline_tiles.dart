import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';

import '../storage/local_store.dart';
import 'offline_tiles_stub.dart'
    if (dart.library.io) 'offline_tiles_io.dart'
    as platform;
import 'tile_policy.dart';

enum OfflineTilesState { none, downloading, paused, ready }

abstract class OfflineTiles extends ChangeNotifier {
  OfflineTilesState get state;

  TileHold get hold;

  double? get progress;

  int get installedBytes;

  DateTime? get updatedAt => null;

  int get revision => 0;

  Future<void> init();

  Future<void> ensure(Map<String, dynamic>? tilesInfo, {bool force = false});

  Uint8List? tile(int z, int x, int y);

  TileProvider provider();

  Future<void> remove();
}

OfflineTiles createOfflineTiles({
  required String regionSlug,
  required String apiBaseUrl,
  required LocalStore store,
  TilePolicy? policy,
  String format = 'png',
}) => platform.create(
  regionSlug: regionSlug,
  apiBaseUrl: apiBaseUrl,
  store: store,
  policy: policy,
  format: format,
);
