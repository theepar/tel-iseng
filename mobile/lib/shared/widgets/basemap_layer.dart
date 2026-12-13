import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart' as vector;
import 'package:vector_tile_renderer/vector_tile_renderer.dart' as renderer;

import '../../core/app_data.dart';
import '../../core/strings/app_strings.dart';
import '../../core/tiles/vector_cache_stub.dart'
    if (dart.library.io) '../../core/tiles/vector_cache_io.dart';

class BasemapLayer extends StatelessWidget {
  const BasemapLayer({super.key});

  static final _theme = renderer.ProvidedThemes.lightTheme();

  @override
  Widget build(BuildContext context) {
    final data = AppData.instance;
    final maps = data.vectorMaps;
    return ValueListenableBuilder(
      valueListenable: maps.layer,
      builder: (context, revision, _) {
        if (!maps.isVisible) return const _RasterLayer();
        final version = maps.version!;
        final center = MapCamera.of(context).center;
        final zoom = maps.maxZoomNear(center);
        return vector.VectorTileLayer(
          key: ValueKey((version, zoom, revision)),
          theme: _theme,
          tileProviders: vector.TileProviders({
            'openmaptiles': maps.provider(zoom),
          }),
          cacheFolder: () => vectorCacheFolder(version),
          layerMode: vector.VectorTileLayerMode.vector,
          concurrency: 2,
          maximumTileSubstitutionDifference: 1,
        );
      },
    );
  }
}

class _RasterLayer extends StatefulWidget {
  const _RasterLayer();

  @override
  State<_RasterLayer> createState() => _RasterLayerState();
}

class _RasterLayerState extends State<_RasterLayer> {
  late final _provider = AppData.instance.tileProvider();

  @override
  Widget build(BuildContext context) => TileLayer(
    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    userAgentPackageName: 'id.teliseng.tel_iseng',
    tileProvider: _provider,
    reset: AppData.instance.tileRefreshes,
  );
}

class BasemapAttribution extends StatelessWidget {
  const BasemapAttribution({super.key, this.style});

  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final maps = AppData.instance.vectorMaps;
    return ValueListenableBuilder(
      valueListenable: maps.layer,
      builder: (context, _, _) => Text(
        maps.isVisible
            ? '© OpenMapTiles · ${AppStrings.osmAttribution}'
            : AppStrings.osmAttribution,
        style: style,
      ),
    );
  }
}
