import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';

import 'offline_tiles.dart';

class StackedTileProvider extends TileProvider {
  StackedTileProvider(this._packs);

  final List<OfflineTiles> _packs;
  late final NetworkTileProvider _network = NetworkTileProvider(
    headers: headers,
  );

  MemoryImage? _local(TileCoordinates coordinates) {
    for (final pack in _packs) {
      final bytes = pack.tile(coordinates.z, coordinates.x, coordinates.y);
      if (bytes != null) return MemoryImage(bytes);
    }
    return null;
  }

  @override
  bool get supportsCancelLoading => true;

  @override
  ImageProvider getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) =>
      _local(coordinates) ??
      _network.getImageWithCancelLoadingSupport(
        coordinates,
        options,
        cancelLoading,
      );

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      _local(coordinates) ?? _network.getImage(coordinates, options);

  @override
  void dispose() {
    _network.dispose();
    super.dispose();
  }
}
