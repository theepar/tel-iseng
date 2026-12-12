import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/strings/app_strings.dart';
import '../../hazard/models/hazard_summary.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../hazard/presentation/hazard_info_card.dart';
import '../../../shared/widgets/map_controls.dart';
import '../../../shared/widgets/map_compass.dart';
import '../../../shared/widgets/device_location_layer.dart';
import '../../settings/presentation/settings_screen.dart';

enum _HistoryFilter {
  recent,
  nearest,
  all,
  volcano,
  earthquake,
  landslide,
  tsunami,
}

class _DisasterEvent {
  const _DisasterEvent({
    required this.category,
    required this.hazardLabel,
    required this.hazardIcon,
    required this.statusLabel,
    required this.isAlertRed,
    required this.timestampLabel,
    required this.title,
    required this.locationAndDistance,
    required this.description,
    required this.isRecent24h,
    required this.center,
    required this.timeValue,
    required this.scaleValue,
    required this.distanceValue,
    required this.distanceKm,
    required this.occurredMinutesAgo,
  });

  final _HistoryFilter category;
  final String hazardLabel;
  final IconData hazardIcon;
  final String statusLabel;
  final bool isAlertRed;
  final String timestampLabel;
  final String title;
  final String locationAndDistance;
  final String description;
  final bool isRecent24h;
  final LatLng center;
  final String timeValue;
  final String scaleValue;
  final String distanceValue;
  final double? distanceKm;
  final int occurredMinutesAgo;

  factory _DisasterEvent.fromLive(HazardEvent e) {
    final s = e.summary;
    final (category, label, icon) = switch (s.kind) {
      HazardKind.volcano => (_HistoryFilter.volcano, 'Gunung Api', Icons.volcano),
      HazardKind.earthquake => (_HistoryFilter.earthquake, 'Gempa', Icons.waves),
      HazardKind.landslide => (_HistoryFilter.landslide, 'Longsor', Icons.terrain),
      HazardKind.tsunami => (_HistoryFilter.tsunami, 'Tsunami', Icons.tsunami),
    };
    return _DisasterEvent(
      category: category,
      hazardLabel: label,
      hazardIcon: icon,
      statusLabel: e.statusLabel,
      isAlertRed: e.isAlertRed,
      timestampLabel: e.timestampLabel,
      title: s.name,
      locationAndDistance: s.regionLabel.isEmpty
          ? s.distanceValue
          : '${s.regionLabel} · ${s.distanceValue}',
      description: s.advisoryText,
      isRecent24h: DateTime.now().difference(e.occurredAt).inHours < 24,
      center: s.center,
      timeValue: s.timeValue,
      scaleValue: s.scaleValue,
      distanceValue: s.distanceValue,
      distanceKm: e.distanceKm,
      occurredMinutesAgo: s.occurredMinutesAgo,
    );
  }

  HazardSummary toHazardSummary() {
    final lat = center.latitude.abs().toStringAsFixed(4);
    final lng = center.longitude.abs().toStringAsFixed(4);
    final latDir = center.latitude < 0 ? 'LS' : 'LU';
    final lngDir = center.longitude >= 0 ? 'BT' : 'BB';

    return HazardSummary(
      name: title,
      regionLabel: locationAndDistance,
      coordsAndUpdated: '$lat° $latDir, $lng° $lngDir · $timestampLabel',
      advisoryText: description,
      center: center,
      timeValue: timeValue,
      scaleValue: scaleValue,
      distanceValue: distanceValue,
      kind: switch (category) {
        _HistoryFilter.earthquake => HazardKind.earthquake,
        _HistoryFilter.landslide => HazardKind.landslide,
        _HistoryFilter.tsunami => HazardKind.tsunami,
        _ => HazardKind.volcano,
      },
      occurredMinutesAgo: occurredMinutesAgo,
    );
  }
}

class DisasterHistoryScreen extends StatefulWidget {
  const DisasterHistoryScreen({super.key, this.onOpenSettings});

  final VoidCallback? onOpenSettings;

  @override
  State<DisasterHistoryScreen> createState() => _DisasterHistoryScreenState();
}

class _DisasterHistoryScreenState extends State<DisasterHistoryScreen> {
  _HistoryFilter _selectedFilter = _HistoryFilter.all;

  @override
  void initState() {
    super.initState();
    AppData.instance.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    AppData.instance.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) setState(() {});
  }

  List<_DisasterEvent> get _events {
    final data = AppData.instance;
    return data.history.map(_DisasterEvent.fromLive).toList();
  }

  static const double _idealNearestRadiusKm = 15.0;

  List<_DisasterEvent> get _filteredEvents {
    final list = switch (_selectedFilter) {
      _HistoryFilter.all => [..._events],
      _HistoryFilter.recent => _events.where((e) => e.isRecent24h).toList(),
      _HistoryFilter.nearest =>
        _events
            .where(
              (e) => (e.distanceKm ?? double.infinity) <= _idealNearestRadiusKm,
            )
            .toList()
          ..sort((a, b) => a.distanceKm!.compareTo(b.distanceKm!)),
      _HistoryFilter.volcano ||
      _HistoryFilter.earthquake ||
      _HistoryFilter.landslide ||
      _HistoryFilter.tsunami =>
        _events.where((e) => e.category == _selectedFilter).toList(),
    };

    if (_selectedFilter != _HistoryFilter.nearest) {
      list.sort((a, b) => a.occurredMinutesAgo.compareTo(b.occurredMinutesAgo));
    }
    return list;
  }

  void _openSettingsScreen() {
    final open = widget.onOpenSettings;
    if (open != null) {
      open();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const SettingsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _filteredEvents;

    return SafeArea(
      bottom: false,
      child: ColoredBox(
        color: const Color(0xFFF8FAFC),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Expanded(
                    child: Text(
                      AppStrings.historyTitle,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryBlue,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    onPressed: _openSettingsScreen,
                    icon: const Icon(
                      Icons.settings,
                      size: 16,
                      color: Colors.white,
                    ),
                    label: const Text(
                      AppStrings.historySettingsButton,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _HistoryFilterChip(
                    icon: Icons.access_time,
                    label: AppStrings.historyFilterRecent,
                    selected: _selectedFilter == _HistoryFilter.recent,
                    onTap: () =>
                        setState(() => _selectedFilter = _HistoryFilter.recent),
                  ),
                  const SizedBox(width: 8),
                  _HistoryFilterChip(
                    icon: Icons.near_me_outlined,
                    label: AppStrings.historyFilterNearest,
                    selected: _selectedFilter == _HistoryFilter.nearest,
                    onTap: () => setState(
                      () => _selectedFilter = _HistoryFilter.nearest,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _HistoryFilterChip(
                    label: AppStrings.historyFilterAll,
                    selected: _selectedFilter == _HistoryFilter.all,
                    onTap: () =>
                        setState(() => _selectedFilter = _HistoryFilter.all),
                  ),
                  const SizedBox(width: 8),
                  _HistoryFilterChip(
                    icon: Icons.volcano,
                    label: AppStrings.historyFilterVolcano,
                    selected: _selectedFilter == _HistoryFilter.volcano,
                    onTap: () => setState(
                      () => _selectedFilter = _HistoryFilter.volcano,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _HistoryFilterChip(
                    icon: Icons.waves,
                    label: AppStrings.historyFilterEarthquake,
                    selected: _selectedFilter == _HistoryFilter.earthquake,
                    onTap: () => setState(
                      () => _selectedFilter = _HistoryFilter.earthquake,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _HistoryFilterChip(
                    icon: Icons.terrain,
                    label: AppStrings.historyFilterLandslide,
                    selected: _selectedFilter == _HistoryFilter.landslide,
                    onTap: () => setState(
                      () => _selectedFilter = _HistoryFilter.landslide,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _HistoryFilterChip(
                    icon: Icons.tsunami,
                    label: AppStrings.historyFilterTsunami,
                    selected: _selectedFilter == _HistoryFilter.tsunami,
                    onTap: () => setState(
                      () => _selectedFilter = _HistoryFilter.tsunami,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final event = items[index];
                  return _DisasterEventCard(
                    event: event,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _DisasterEventMapScreen(
                            summary: event.toHazardSummary(),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryFilterChip extends StatelessWidget {
  const _HistoryFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.primaryBlue : AppColors.surfaceWhite,
      animationDuration: Motion.selectionDuration,
      borderRadius: BorderRadius.circular(20),
      child: PressableInkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: selected ? null : Border.all(color: AppColors.divider),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 15,
                  color: selected ? Colors.white : AppColors.textSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DisasterEventCard extends StatelessWidget {
  const _DisasterEventCard({
    required this.event,
    required this.onTap,
  });

  final _DisasterEvent event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final statusBg = event.isAlertRed
        ? const Color(0xFFFEE2E2)
        : const Color(0xFFE0F0FF);
    final statusFg =
        event.isAlertRed ? AppColors.iconRed : AppColors.primaryBlue;
    final hazardIconColor = switch (event.category) {
      _HistoryFilter.volcano => AppColors.iconRed,
      _HistoryFilter.earthquake => AppColors.primaryBlue,
      _HistoryFilter.tsunami => const Color(0xFF0284C7),
      _ => const Color(0xFF1E293B),
    };

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0B0F172A),
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: PressableInkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      event.hazardIcon,
                      size: 13,
                      color: hazardIconColor,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      event.hazardLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  event.statusLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: statusFg,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  event.timestampLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            event.title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                size: 14,
                color: AppColors.primaryBlue,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  event.locationAndDistance,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            event.description,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: AppColors.textSecondary,
            ),
          ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DisasterEventMapScreen extends StatefulWidget {
  const _DisasterEventMapScreen({required this.summary});

  final HazardSummary summary;

  @override
  State<_DisasterEventMapScreen> createState() =>
      _DisasterEventMapScreenState();
}

class _DisasterEventMapScreenState extends State<_DisasterEventMapScreen>
    with SingleTickerProviderStateMixin {
  late final TileProvider _tileProvider = AppData.instance.tileProvider();

  final MapController _mapController = MapController();
  late final _camera = MapCameraAnimator(_mapController, this);

  void _zoomBy(double delta) => _camera.zoomBy(delta, min: 4, max: 18);

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              interactionOptions: MapCompass.interactions,
              initialCenter: widget.summary.center,
              initialZoom: 12.0,
              minZoom: 4.0,
              maxZoom: 18.0,
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'id.teliseng.tel_iseng',
                tileProvider: _tileProvider,
              ),
              MarkerLayer(
                rotate: true,
                markers: [
                  Marker(
                    point: widget.summary.center,
                    width: 38,
                    height: 38,
                    child: const Icon(
                      Icons.warning_amber_rounded,
                      color: AppColors.iconRed,
                      size: 34,
                    ),
                  ),
                ],
              ),
              const DeviceLocationLayer(),
            ],
          ),
          Positioned(
            top: topPadding + 12,
            left: 16,
            child: Row(
              children: [
                Material(
                  color: AppColors.surfaceWhite,
                  shape: const CircleBorder(),
                  elevation: 3,
                  shadowColor: AppColors.shadow,
                  child: PressableInkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.of(context).pop(),
                    child: const SizedBox(
                      width: 42,
                      height: 42,
                      child: Icon(
                        Icons.arrow_back,
                        size: 20,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    AppStrings.osmAttribution,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: topPadding + 52,
            right: 16,
            child: MapControls(
              mapController: _mapController,
              onZoomIn: () => _zoomBy(1),
              onZoomOut: () => _zoomBy(-1),
              onLayersPressed: () =>
                  _camera.moveTo(widget.summary.center, 12.0),
              onLocate: (point) => _camera.moveTo(point, 14),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: bottomPadding + 18,
            child: HazardInfoCard(
              summary: widget.summary,
              fetchedAt: AppData.instance.sync.magma?.fetchedAt,
              stale: AppData.instance.sync.magma?.stale ?? false,
            ),
          ),
        ],
      ),
    );
  }
}
