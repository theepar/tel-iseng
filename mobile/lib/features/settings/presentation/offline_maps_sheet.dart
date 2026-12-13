import 'package:flutter/material.dart';

import '../../../core/app_data.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/tiles/offline_tiles.dart';
import '../../../core/tiles/tile_policy.dart';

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
          listenable: data,
          builder: (context, _) => _OfflineMapsContents(data: data),
        ),
      ),
    );

String _megabytes(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceFirst('.', ',')} MB';

class _OfflineMapsContents extends StatelessWidget {
  const _OfflineMapsContents({required this.data});

  final AppData data;

  bool _needsDownload(OfflineTiles tiles, int size) =>
      size > 0 &&
      (tiles.state != OfflineTilesState.ready || tiles.hold != TileHold.none);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stored = data.baseTiles.installedBytes + data.tiles.installedBytes;
    final downloading =
        data.baseTiles.state == OfflineTilesState.downloading ||
        data.tiles.state == OfflineTilesState.downloading;
    final canDownload =
        !downloading &&
        (_needsDownload(data.baseTiles, data.baseTilesSizeBytes) ||
            _needsDownload(data.tiles, data.tilesSizeBytes));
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
                  if (stored > 0)
                    Text(
                      '${_megabytes(stored)} tersimpan di perangkat',
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.divider),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              _PackStatus(
                title: 'Indonesia',
                detail: 'Peta dasar · Zoom 0–9',
                tiles: data.baseTiles,
                size: data.baseTilesSizeBytes,
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              _PackStatus(
                title: 'Magelang–Sleman',
                detail: 'Peta detail · Zoom 10–16',
                tiles: data.tiles,
                size: data.tilesSizeBytes,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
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
        if (canDownload) ...[
          const SizedBox(height: 16),
          if (data.online)
            FilledButton.icon(
              onPressed: data.downloadTilesNow,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                backgroundColor: const Color(0xFF005FBA),
                foregroundColor: AppColors.surfaceWhite,
              ),
              icon: const Icon(Icons.download_outlined),
              label: const Text('Unduh sekarang'),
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

class _PackStatus extends StatelessWidget {
  const _PackStatus({
    required this.title,
    required this.detail,
    required this.tiles,
    required this.size,
  });

  final String title;
  final String detail;
  final OfflineTiles tiles;
  final int size;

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
        'Mengunduh ${((tiles.progress ?? 0) * 100).round()}%',
        Icons.downloading,
      ),
      (_, OfflineTilesState.paused) => (
        'Unduhan terjeda',
        Icons.pause_circle_outline,
      ),
      _ => (
        size > 0 ? 'Belum diunduh' : 'Paket belum tersedia',
        Icons.cloud_download_outlined,
      ),
    };
    final bytes = ready ? tiles.installedBytes : size;
    final statusColor = ready
        ? const Color(0xFF14633C)
        : AppColors.textSecondary;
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
          if (tiles.state == OfflineTilesState.downloading) ...[
            const SizedBox(height: 8),
            MotionProgressBar(value: tiles.progress, minHeight: 4),
          ],
        ],
      ),
    );
  }
}
