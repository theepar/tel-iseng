import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/strings/app_strings.dart';
import '../../hazard/models/hazard_style.dart';
import '../../hazard/models/hazard_summary.dart';
import '../../hazard/data/magma_map.dart';
import '../../hazard/presentation/hazard_layer_sheet.dart';
import '../data/magma_history.dart';
import 'hazard_zone_info.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../hazard/presentation/hazard_info_card.dart';
import '../../hazard/presentation/hazard_pin.dart';
import '../../../shared/widgets/map_card.dart';
import '../../../shared/widgets/map_controls.dart';
import '../../../shared/widgets/map_compass.dart';
import '../../../shared/widgets/device_location_layer.dart';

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
    this.area = '',
    this.safeRadiusKm = 0,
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
  final String area;
  final double safeRadiusKm;

  bool get hasLocation => center != noLocation;

  factory _DisasterEvent.fromLive(HazardEvent e) {
    final s = e.summary;
    final (category, label) = switch (s.kind) {
      HazardKind.volcano => (_HistoryFilter.volcano, 'Gunung Api'),
      HazardKind.earthquake => (_HistoryFilter.earthquake, 'Gempa Bumi'),
      HazardKind.landslide => (_HistoryFilter.landslide, 'Gerakan Tanah'),
      HazardKind.tsunami => (_HistoryFilter.tsunami, 'Tsunami'),
    };
    return _DisasterEvent(
      category: category,
      hazardLabel: label,
      hazardIcon: s.kind.icon,
      statusLabel: e.statusLabel,
      isAlertRed: e.isAlertRed,
      timestampLabel: e.timestampLabel,
      title: s.name,
      locationAndDistance: s.regionLabel.isEmpty
          ? s.distanceValue
          : '${s.regionLabel} · ${s.distanceValue}',
      description: s.advisoryText,
      area: s.area,
      safeRadiusKm: s.safeRadiusKm,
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
      area: area,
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
      safeRadiusKm: safeRadiusKm,
    );
  }
}

class DisasterHistoryScreen extends StatefulWidget {
  const DisasterHistoryScreen({super.key});

  @override
  State<DisasterHistoryScreen> createState() => _DisasterHistoryScreenState();
}

class _DisasterHistoryScreenState extends State<DisasterHistoryScreen> {
  _HistoryFilter _selectedFilter = _HistoryFilter.all;

  @override
  void initState() {
    super.initState();
    AppData.instance.addListener(_onDataChanged);
    MagmaHistoryStore.events.addListener(_onDataChanged);
    MagmaHistoryStore.load();
  }

  @override
  void dispose() {
    AppData.instance.removeListener(_onDataChanged);
    MagmaHistoryStore.events.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) setState(() {});
  }

  static const _eventsTtl = Duration(minutes: 1);

  List<HazardEvent>? _sourceFull;
  List<HazardEvent>? _sourceRecent;
  List<_DisasterEvent> _eventsCache = const [];
  DateTime _eventsBuiltAt = DateTime.fromMillisecondsSinceEpoch(0);
  List<_DisasterEvent>? _filteredCache;
  _HistoryFilter? _filteredFilter;
  int _filteredRadius = -1;

  List<_DisasterEvent> get _events {
    final full = MagmaHistoryStore.events.value;
    final recent = AppData.instance.history;
    final now = DateTime.now();
    if (!identical(full, _sourceFull) ||
        !identical(recent, _sourceRecent) ||
        now.difference(_eventsBuiltAt) >= _eventsTtl) {
      _sourceFull = full;
      _sourceRecent = recent;
      _eventsBuiltAt = now;
      _eventsCache = mergeHistory(
        full,
        recent,
      ).map(_DisasterEvent.fromLive).toList();
      _filteredCache = null;
    }
    return _eventsCache;
  }

  int get _nearestRadiusKm => AppData.instance.nearestRadiusKm;

  List<_DisasterEvent> get _filteredEvents {
    final events = _events;
    final cached = _filteredCache;
    if (cached != null &&
        _filteredFilter == _selectedFilter &&
        _filteredRadius == _nearestRadiusKm) {
      return cached;
    }
    final list = switch (_selectedFilter) {
      _HistoryFilter.all => [...events],
      _HistoryFilter.recent => events.where((e) => e.isRecent24h).toList(),
      _HistoryFilter.nearest =>
        events
            .where((e) => (e.distanceKm ?? double.infinity) <= _nearestRadiusKm)
            .toList()
          ..sort((a, b) => a.distanceKm!.compareTo(b.distanceKm!)),
      _HistoryFilter.volcano ||
      _HistoryFilter.earthquake ||
      _HistoryFilter.landslide ||
      _HistoryFilter.tsunami =>
        events.where((e) => e.category == _selectedFilter).toList(),
    };

    if (_selectedFilter != _HistoryFilter.nearest) {
      list.sort((a, b) => a.occurredMinutesAgo.compareTo(b.occurredMinutesAgo));
    }
    _filteredCache = list;
    _filteredFilter = _selectedFilter;
    _filteredRadius = _nearestRadiusKm;
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final items = _filteredEvents;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: 16,
        title: const Text(
          AppStrings.historyTitle,
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: AppColors.divider),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _HistoryFilterChip(
                  label: AppStrings.historyFilterAll,
                  selected: _selectedFilter == _HistoryFilter.all,
                  onTap: () =>
                      setState(() => _selectedFilter = _HistoryFilter.all),
                ),
                const SizedBox(width: 8),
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
                  label: AppStrings.historyFilterNearestKm(_nearestRadiusKm),
                  selected: _selectedFilter == _HistoryFilter.nearest,
                  onTap: () =>
                      setState(() => _selectedFilter = _HistoryFilter.nearest),
                ),
                const SizedBox(width: 8),
                _HistoryFilterChip(
                  icon: HazardKind.volcano.icon,
                  label: AppStrings.historyFilterVolcano,
                  selected: _selectedFilter == _HistoryFilter.volcano,
                  onTap: () =>
                      setState(() => _selectedFilter = _HistoryFilter.volcano),
                ),
                const SizedBox(width: 8),
                _HistoryFilterChip(
                  icon: HazardKind.earthquake.icon,
                  label: AppStrings.historyFilterEarthquake,
                  selected: _selectedFilter == _HistoryFilter.earthquake,
                  onTap: () => setState(
                    () => _selectedFilter = _HistoryFilter.earthquake,
                  ),
                ),
                const SizedBox(width: 8),
                _HistoryFilterChip(
                  icon: HazardKind.landslide.icon,
                  label: AppStrings.historyFilterLandslide,
                  selected: _selectedFilter == _HistoryFilter.landslide,
                  onTap: () => setState(
                    () => _selectedFilter = _HistoryFilter.landslide,
                  ),
                ),
                const SizedBox(width: 8),
                _HistoryFilterChip(
                  icon: HazardKind.tsunami.icon,
                  label: AppStrings.historyFilterTsunami,
                  selected: _selectedFilter == _HistoryFilter.tsunami,
                  onTap: () =>
                      setState(() => _selectedFilter = _HistoryFilter.tsunami),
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
                return Reveal.item(
                  index,
                  _DisasterEventCard(
                    event: event,
                    onTap: () {
                      if (!event.hasLocation) {
                        _showDetail(context, event);
                        return;
                      }
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _DisasterEventMapScreen(
                            summary: event.toHazardSummary(),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

void _showDetail(BuildContext context, _DisasterEvent event) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: Motion.instance.overlayStyle,
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.75,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              event.title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              [event.locationAndDistance, event.timestampLabel].join('\n'),
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              event.description,
              style: const TextStyle(fontSize: 13.5, height: 1.5),
            ),
          ],
        ),
      ),
    ),
  );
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
  const _DisasterEventCard({required this.event, required this.onTap});

  final _DisasterEvent event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final statusBg = event.isAlertRed
        ? const Color(0xFFFEE2E2)
        : const Color(0xFFE0F0FF);
    final statusFg = event.isAlertRed
        ? AppColors.iconRed
        : AppColors.primaryBlue;
    final hazardIconColor = switch (event.category) {
      _HistoryFilter.earthquake => HazardKind.earthquake.color,
      _HistoryFilter.landslide => HazardKind.landslide.color,
      _HistoryFilter.tsunami => HazardKind.tsunami.color,
      _ => HazardKind.volcano.color,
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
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
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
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
  bool _cardVisible = true;

  void _dismissCard() {
    if (_cardVisible) setState(() => _cardVisible = false);
  }

  void _zoomBy(double delta) => _camera.zoomBy(delta, min: 4, max: 18);

  CameraFit? _fitCoverage() {
    final meters = widget.summary.safeRadiusKm * 1000;
    if (meters <= 0) return null;
    const distance = Distance();
    return CameraFit.coordinates(
      coordinates: [
        for (final bearing in const [0, 90, 180, 270])
          distance.offset(widget.summary.center, meters, bearing),
      ],
      padding: const EdgeInsets.all(40),
      maxZoom: 12,
    );
  }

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
              interactionOptions: MapCompass.interactionsFor(context),
              initialCenter: widget.summary.center,
              onTap: (_, _) => _dismissCard(),
              initialZoom: 12.0,
              initialCameraFit: _fitCoverage(),
              minZoom: 4.0,
              maxZoom: 18.0,
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'id.teliseng.tel_iseng',
                tileProvider: _tileProvider,
              ),
              if (_cardVisible) HazardSelectionCircle(hazard: widget.summary),
              MarkerLayer(
                rotate: true,
                markers: [
                  Marker(
                    point: widget.summary.center,
                    width: 64,
                    height: 64,
                    child: Semantics(
                      button: true,
                      label: 'Pinpoint ${widget.summary.name}',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _cardVisible = true),
                        child: Pressable(
                          child: HazardPin(
                            hazard: widget.summary,
                            selected: _cardVisible,
                          ),
                        ),
                      ),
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
            top: topPadding + 64,
            left: 16,
            right: 76,
            child: HazardZoneInfo(point: widget.summary.center),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: bottomPadding + 18,
            child: MapCardTransition(
              child: _cardVisible
                  ? HazardInfoCard(
                      summary: widget.summary,
                      fetchedAt: AppData.instance.sync.statusAsOf,
                      stale: AppData.instance.sync.magma?.stale ?? false,
                      onSwipeDown: _dismissCard,
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
