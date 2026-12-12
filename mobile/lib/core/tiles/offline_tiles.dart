import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';

import '../storage/local_store.dart';
import 'offline_tiles_stub.dart'
    if (dart.library.io) 'offline_tiles_io.dart'
    as platform;

enum OfflineTilesState { none, downloading, paused, ready }

abstract class OfflineTiles extends ChangeNotifier {
  OfflineTilesState get state;

  double? get progress;

  int get installedBytes;

  Future<void> init();

  Future<void> ensure(Map<String, dynamic>? tilesInfo);

  TileProvider provider();

  Future<void> remove();
}

OfflineTiles createOfflineTiles({
  required String regionSlug,
  required String apiBaseUrl,
  required LocalStore store,
}) => platform.create(
  regionSlug: regionSlug,
  apiBaseUrl: apiBaseUrl,
  store: store,
);
