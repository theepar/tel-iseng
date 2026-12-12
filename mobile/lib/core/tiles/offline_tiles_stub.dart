import 'package:flutter_map/flutter_map.dart';

import '../storage/local_store.dart';
import 'offline_tiles.dart';

OfflineTiles create({
  required String regionSlug,
  required String apiBaseUrl,
  required LocalStore store,
}) => _NetworkOnlyTiles();

class _NetworkOnlyTiles extends OfflineTiles {
  @override
  OfflineTilesState get state => OfflineTilesState.none;

  @override
  double? get progress => null;

  @override
  int get installedBytes => 0;

  @override
  Future<void> init() async {}

  @override
  Future<void> ensure(Map<String, dynamic>? tilesInfo) async {}

  @override
  TileProvider provider() => NetworkTileProvider();

  @override
  Future<void> remove() async {}
}
