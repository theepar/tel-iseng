import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';

import '../storage/local_store.dart';
import 'offline_tiles.dart';
import 'tile_policy.dart';

OfflineTiles create({
  required String regionSlug,
  required String apiBaseUrl,
  required LocalStore store,
  TilePolicy? policy,
  String format = 'png',
}) => _NetworkOnlyTiles();

class _NetworkOnlyTiles extends OfflineTiles {
  @override
  OfflineTilesState get state => OfflineTilesState.none;

  @override
  TileHold get hold => TileHold.none;

  @override
  double? get progress => null;

  @override
  int get installedBytes => 0;

  @override
  Future<void> init() async {}

  @override
  Future<void> ensure(
    Map<String, dynamic>? tilesInfo, {
    bool force = false,
  }) async {}

  @override
  Uint8List? tile(int z, int x, int y) => null;

  @override
  TileProvider provider() => NetworkTileProvider();

  @override
  Future<void> remove() async {}
}
