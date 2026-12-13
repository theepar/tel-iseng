import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/tiles/offline_tiles.dart';
import '../../../core/tiles/tile_policy.dart';
import '../../../core/tiles/vector_maps.dart';
import '../../../core/utils/format.dart';

class _IslandDef {
  const _IslandDef({
    required this.id,
    required this.name,
    required this.cities,
    required this.minLat,
    required this.maxLat,
    required this.minLng,
    required this.maxLng,
  });

  final String id;
  final String name;
  final String cities;
  final double minLat;
  final double maxLat;
  final double minLng;
  final double maxLng;

  bool contains(LatLng pos) =>
      pos.latitude >= minLat &&
      pos.latitude <= maxLat &&
      pos.longitude >= minLng &&
      pos.longitude <= maxLng;
}

const _indonesiaIslands = <_IslandDef>[
  _IslandDef(
    id: 'jawa-bali',
    name: 'Jawa dan Bali',
    cities: 'Banten, DKI, Jabar, Jateng, DIY, Jatim, Bali',
    minLat: -9.5,
    maxLat: -5.0,
    minLng: 104.7,
    maxLng: 116.1,
  ),
  _IslandDef(
    id: 'sumatra',
    name: 'Sumatra',
    cities: 'Aceh, Sumut, Sumbar, Riau, Sumsel, Lampung',
    minLat: -6.5,
    maxLat: 6.7,
    minLng: 94.0,
    maxLng: 106.5,
  ),
  _IslandDef(
    id: 'kalimantan',
    name: 'Kalimantan',
    cities: 'Kalbar, Kalteng, Kalsel, Kaltim, Kaltara',
    minLat: -4.6,
    maxLat: 4.7,
    minLng: 108.0,
    maxLng: 119.7,
  ),
  _IslandDef(
    id: 'sulawesi',
    name: 'Sulawesi',
    cities: 'Sulut, Sulteng, Sulsel, Sultra, Gorontalo',
    minLat: -7.8,
    maxLat: 6.0,
    minLng: 117.7,
    maxLng: 127.7,
  ),
  _IslandDef(
    id: 'nusa-tenggara',
    name: 'Nusa Tenggara',
    cities: 'NTB, NTT dan sekitarnya',
    minLat: -11.6,
    maxLat: -7.4,
    minLng: 115.6,
    maxLng: 125.5,
  ),
  _IslandDef(
    id: 'maluku',
    name: 'Maluku',
    cities: 'Maluku dan Maluku Utara',
    minLat: -9.2,
    maxLat: 3.3,
    minLng: 123.5,
    maxLng: 135.8,
  ),
  _IslandDef(
    id: 'papua',
    name: 'Papua',
    cities: 'Papua Barat, Papua Tengah, Papua, Papua Selatan',
    minLat: -10.1,
    maxLat: 1.8,
    minLng: 129.0,
    maxLng: 141.5,
  ),
];

_IslandDef _detectIsland(LatLng pos) {
  for (final island in _indonesiaIslands) {
    if (island.contains(pos)) return island;
  }
  return _indonesiaIslands.first;
}

Future<void> showOfflineMapsSheet(BuildContext context, AppData data) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: AppColors.surfaceWhite,
      sheetAnimationStyle: Motion.instance.overlayStyle,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([data, data.vectorMaps]),
          builder: (context, _) => _OfflineMapsContents(data: data),
        ),
      ),
    );

String _megabytes(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceFirst('.', ',')} MB';

String? _updatedText(DateTime? t) =>
    t == null ? null : 'Diperbarui ${formatDayClock(t)}';

class _OfflineMapsContents extends StatelessWidget {
  const _OfflineMapsContents({required this.data});

  final AppData data;

  bool _needsDownload(OfflineTiles tiles, int size) =>
      size > 0 &&
      (tiles.state != OfflineTilesState.ready || tiles.hold != TileHold.none);

  VectorPack? _matchPack(List<VectorPack> packs, String slugPart) {
    for (final pack in packs) {
      if (pack.slug.toLowerCase().contains(slugPart)) return pack;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maps = data.vectorMaps;
    final packs = maps.packs.toList();
    final hasVectorPacks = packs.isNotEmpty;
    final currentIsland = _detectIsland(data.userPosition);
    final otherIslands = _indonesiaIslands
        .where((i) => i.id != currentIsland.id)
        .toList();
    final selectedOthers = data.selectedIslandPacks;

    final stored = hasVectorPacks
        ? packs.fold(0, (total, pack) => total + pack.tiles.installedBytes) +
              data.tiles.installedBytes
        : data.tiles.installedBytes + data.baseTiles.installedBytes;
    final regionSize = data.regionTilesSizeBytes;
    final baseSize = data.baseTilesSizeBytes;
    final currentVectorPack = _matchPack(packs, currentIsland.id);
    final baseVectorPack = _matchPack(packs, 'indonesia');
    final currentTiles = currentVectorPack?.tiles ?? data.tiles;
    final currentSize = currentVectorPack?.size ?? regionSize;
    final regionMinZ =
        currentVectorPack?.minZoom ?? data.sync.pack?.region?.minZoom ?? 10;
    final regionMaxZ =
        currentVectorPack?.maxZoom ?? data.sync.pack?.region?.maxZoom ?? 16;

    final downloading =
        currentTiles.state == OfflineTilesState.downloading ||
        data.baseTiles.state == OfflineTilesState.downloading ||
        packs.any((p) => maps.active(p));
    final canDownloadCurrent =
        !downloading && _needsDownload(currentTiles, currentSize);
    final canDownloadSelected = selectedOthers.any((id) {
      final match = _matchPack(packs, id);
      if (match == null) return false;
      return match.tiles.state != OfflineTilesState.ready &&
          !maps.active(match) &&
          maps.position(match) == 0 &&
          maps.canDownload;
    });
    final canDownloadBase =
        baseVectorPack != null &&
        baseVectorPack.tiles.state != OfflineTilesState.ready &&
        !maps.active(baseVectorPack) &&
        maps.position(baseVectorPack) == 0 &&
        maps.canDownload;

    final maxPackBytes = currentSize > baseSize ? currentSize : baseSize;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      shrinkWrap: true,
      children: [
        Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF3FF),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.map_outlined, color: Color(0xFF075CAC)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Peta offline',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    stored > 0
                        ? '${_megabytes(stored)} tersimpan di perangkat'
                        : 'Terdeteksi otomatis di ${currentIsland.name}',
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.my_location_rounded,
                    size: 13,
                    color: AppColors.primaryBlue,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Lokasi Anda · ${currentIsland.name}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryBlue,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFFFAFCFF),
            border: Border.all(
              color: AppColors.primaryBlue.withValues(alpha: 0.45),
            ),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Expanded(
                child: _PackStatus(
                  title: currentIsland.name,
                  detail: currentSize > 0
                      ? 'Terpilih otomatis · Zoom $regionMinZ–$regionMaxZ'
                      : 'Terpilih otomatis · ${currentIsland.cities}',
                  tiles: currentTiles,
                  size: currentSize,
                  updatedAt:
                      currentVectorPack?.updatedAt ?? currentTiles.updatedAt,
                  queued:
                      currentVectorPack != null &&
                          maps.position(currentVectorPack) > 0 &&
                          !maps.active(currentVectorPack)
                      ? maps.position(currentVectorPack)
                      : null,
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(right: 12),
                child: Icon(
                  Icons.check_box_rounded,
                  color: AppColors.primaryBlue,
                  size: 22,
                ),
              ),
            ],
          ),
        ),
        if (baseVectorPack != null) ...[
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.divider),
              borderRadius: BorderRadius.circular(18),
            ),
            child: _PackStatus(
              title: 'Indonesia (Dasar)',
              detail:
                  'Peta dasar · Zoom ${baseVectorPack.minZoom}–${baseVectorPack.maxZoom}',
              tiles: baseVectorPack.tiles,
              size: baseVectorPack.size,
              updatedAt: baseVectorPack.updatedAt,
              queued:
                  maps.position(baseVectorPack) > 0 &&
                      !maps.active(baseVectorPack)
                  ? maps.position(baseVectorPack)
                  : null,
            ),
          ),
        ] else if (baseSize > 0 || data.baseTiles.installedBytes > 0) ...[
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.divider),
              borderRadius: BorderRadius.circular(18),
            ),
            child: _PackStatus(
              title: 'Indonesia (Dasar)',
              detail: 'Peta dasar · Zoom 0–9',
              tiles: data.baseTiles,
              size: baseSize,
              updatedAt: data.baseTiles.updatedAt,
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          'Pulau lainnya',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 3),
        const Text(
          'Centang pulau lain selain lokasi Anda untuk disiapkan secara offline.',
          style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 10),
        for (final island in otherIslands) ...[
          _IslandChecklistTile(
            island: island,
            checked: selectedOthers.contains(island.id),
            pack: _matchPack(packs, island.id),
            maps: maps,
            onToggle: () => data.toggleIslandPack(island.id),
          ),
          const SizedBox(height: 8),
        ],
        if (hasVectorPacks ||
            maxPackBytes >= TilePolicy.largeBytes ||
            selectedOthers.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Jaringan unduhan',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Berlaku untuk unduhan 25 MB ke atas.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<TileNetwork>(
            initialValue: data.tileNetwork,
            isExpanded: true,
            decoration: InputDecoration(
              filled: true,
              fillColor: const Color(0xFFF5F7FA),
              prefixIcon: const Icon(Icons.wifi_outlined),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
            items: const [
              DropdownMenuItem(
                value: TileNetwork.ask,
                child: Text('Tanya saat pakai data seluler'),
              ),
              DropdownMenuItem(
                value: TileNetwork.wifiOnly,
                child: Text('Wi-Fi saja'),
              ),
              DropdownMenuItem(
                value: TileNetwork.anyNetwork,
                child: Text('Semua jaringan'),
              ),
            ],
            onChanged: (value) {
              if (value != null) data.setTileNetwork(value);
            },
          ),
        ],
        if (canDownloadCurrent || canDownloadSelected || canDownloadBase) ...[
          const SizedBox(height: 16),
          if (data.online)
            FilledButton.icon(
              onPressed: () {
                if (currentVectorPack != null &&
                    currentVectorPack.tiles.state != OfflineTilesState.ready) {
                  if (currentVectorPack.tiles.hold == TileHold.needsChoice) {
                    maps.approveCellular(currentVectorPack);
                  } else {
                    maps.enqueue(currentVectorPack);
                  }
                }
                if (baseVectorPack != null &&
                    baseVectorPack.tiles.state != OfflineTilesState.ready) {
                  maps.enqueue(baseVectorPack);
                }
                data.downloadSelectedIslands();
              },
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                backgroundColor: const Color(0xFF005FBA),
                foregroundColor: AppColors.surfaceWhite,
              ),
              icon: const Icon(Icons.download_outlined),
              label: Text(
                selectedOthers.isEmpty
                    ? 'Unduh ${currentIsland.name}'
                    : 'Unduh pulau terpilih',
              ),
            )
          else
            const Text(
              'Sambungkan internet untuk mengunduh.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
        ],
      ],
    );
  }
}

class _IslandChecklistTile extends StatelessWidget {
  const _IslandChecklistTile({
    required this.island,
    required this.checked,
    required this.pack,
    required this.maps,
    required this.onToggle,
  });

  final _IslandDef island;
  final bool checked;
  final VectorPack? pack;
  final VectorMaps maps;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final tiles = pack?.tiles;
    final inProgress =
        (pack != null && maps.active(pack!)) ||
        tiles?.state == OfflineTilesState.downloading;
    final ready =
        tiles?.state == OfflineTilesState.ready && tiles?.hold == TileHold.none;
    final queued = pack != null && maps.position(pack!) > 0 && !inProgress
        ? maps.position(pack!)
        : null;
    final progress = tiles?.progress;
    final totalBytes = pack?.size ?? 0;
    final pct = ((progress ?? 0) * 100).round();
    final doneBytes = totalBytes > 0
        ? ((progress ?? 0) * totalBytes).round()
        : 0;

    final statusLine = switch ((inProgress, ready, tiles?.hold, tiles?.state)) {
      (true, _, _, _) =>
        totalBytes > 0
            ? 'Mengunduh $pct% · ${_megabytes(doneBytes)} / ${_megabytes(totalBytes)}'
            : 'Mengunduh $pct%',
      (_, true, _, _) => '${_megabytes(tiles!.installedBytes)} · Siap offline',
      (_, _, TileHold.needsChoice, _) =>
        'Menunggu izin data seluler · ${_megabytes(totalBytes)}',
      (_, _, TileHold.waitingForWifi, _) =>
        'Menunggu Wi-Fi · ${_megabytes(totalBytes)}',
      (_, _, _, OfflineTilesState.paused) =>
        'Unduhan terjeda · ${_megabytes(totalBytes)}',
      _ when queued != null => 'Antrean $queued · ${_megabytes(totalBytes)}',
      _ =>
        pack != null
            ? 'Zoom ${pack!.minZoom}–${pack!.maxZoom} · ${_megabytes(pack!.size)}'
            : island.cities,
    };

    final updated = _updatedText(pack?.updatedAt);

    return Material(
      color: checked ? const Color(0xFFF8FBFF) : AppColors.surfaceWhite,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onToggle,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: checked ? AppColors.primaryBlue : AppColors.divider,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Checkbox(
                    value: checked,
                    onChanged: (_) => onToggle(),
                    activeColor: AppColors.primaryBlue,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                island.name,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            if (ready)
                              const Icon(
                                Icons.check_circle_rounded,
                                size: 17,
                                color: Color(0xFF14633C),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusLine,
                          style: TextStyle(
                            fontSize: 12,
                            color: ready
                                ? const Color(0xFF14633C)
                                : inProgress
                                ? AppColors.primaryBlue
                                : AppColors.textSecondary,
                            fontWeight: (ready || inProgress)
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                        if (updated != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            updated,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (inProgress) ...[
                const SizedBox(height: 8),
                MotionProgressBar(value: progress, minHeight: 5),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PackStatus extends StatelessWidget {
  const _PackStatus({
    required this.title,
    required this.detail,
    required this.tiles,
    required this.size,
    this.updatedAt,
    this.queued,
  });

  final String title;
  final String detail;
  final OfflineTiles tiles;
  final int size;
  final DateTime? updatedAt;
  final int? queued;

  @override
  Widget build(BuildContext context) {
    final ready =
        tiles.state == OfflineTilesState.ready && tiles.hold == TileHold.none;
    final (status, icon) = switch ((tiles.hold, tiles.state)) {
      (TileHold.needsChoice, _) => (
        'Menunggu izin data seluler',
        Icons.sim_card_outlined,
      ),
      (TileHold.waitingForWifi, _) => ('Menunggu Wi-Fi', Icons.wifi_outlined),
      (_, OfflineTilesState.ready) => (
        'Siap offline',
        Icons.check_circle_outline,
      ),
      (_, OfflineTilesState.downloading) => (
        size > 0
            ? 'Mengunduh ${((tiles.progress ?? 0) * 100).round()}% · ${_megabytes(((tiles.progress ?? 0) * size).round())} / ${_megabytes(size)}'
            : 'Mengunduh ${((tiles.progress ?? 0) * 100).round()}%',
        Icons.downloading,
      ),
      (_, OfflineTilesState.paused) => (
        'Unduhan terjeda',
        Icons.pause_circle_outline,
      ),
      _ when queued != null => ('Antrean $queued', Icons.schedule_outlined),
      _ => (
        size > 0 ? 'Belum diunduh' : 'Paket pulau menunggu server',
        Icons.cloud_download_outlined,
      ),
    };
    final bytes = ready ? tiles.installedBytes : size;
    final statusColor = ready
        ? const Color(0xFF14633C)
        : tiles.state == OfflineTilesState.downloading
        ? AppColors.primaryBlue
        : AppColors.textSecondary;
    final updated = _updatedText(updatedAt ?? tiles.updatedAt);

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 3),
          Text(
            bytes > 0 ? '$detail · ${_megabytes(bytes)}' : detail,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Icon(icon, size: 16, color: statusColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  status,
                  style: TextStyle(
                    color: statusColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (updated != null) ...[
            const SizedBox(height: 4),
            Text(
              updated,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppColors.textMuted,
              ),
            ),
          ],
          if (tiles.state == OfflineTilesState.downloading) ...[
            const SizedBox(height: 8),
            MotionProgressBar(value: tiles.progress, minHeight: 6),
          ],
        ],
      ),
    );
  }
}
