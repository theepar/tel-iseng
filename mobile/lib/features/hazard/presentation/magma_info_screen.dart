import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/network/api_client.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_text.dart';
import '../../../shared/widgets/freshness_badge.dart';
import '../../../shared/widgets/magma_attribution.dart';
import '../data/magma_feed.dart';
import 'magma_info_cards.dart';

const _sectionIcons = {
  MagmaSection.summary: Icons.dashboard_outlined,
  MagmaSection.vona: Icons.flight,
  MagmaSection.reports: Icons.monitor_heart_outlined,
  MagmaSection.press: Icons.campaign_outlined,
  MagmaSection.cctv: Icons.videocam_outlined,
  MagmaSection.seismograms: Icons.graphic_eq,
};

const _sectionLabels = {
  MagmaSection.summary: AppStrings.magmaSummaryTab,
  MagmaSection.vona: AppStrings.magmaVonaTab,
  MagmaSection.reports: AppStrings.magmaReportsTab,
  MagmaSection.press: AppStrings.magmaPressTab,
  MagmaSection.cctv: AppStrings.magmaCctvTab,
  MagmaSection.seismograms: AppStrings.magmaSeismogramTab,
};

class MagmaInfoScreen extends StatelessWidget {
  const MagmaInfoScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      animationDuration: Motion.instance.enabled ? null : Duration.zero,
      length: MagmaSection.values.length,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          backgroundColor: AppColors.surfaceWhite,
          surfaceTintColor: Colors.transparent,
          title: const Text(AppStrings.magmaInfo),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: AppColors.primaryBlue,
            unselectedLabelColor: AppColors.textMuted,
            indicatorColor: AppColors.primaryBlue,
            indicatorWeight: 3,
            labelStyle: const TextStyle(fontWeight: FontWeight.w800),
            tabs: [
              for (final section in MagmaSection.values)
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_sectionIcons[section], size: 18),
                      const SizedBox(width: 6),
                      Text(_sectionLabels[section]!),
                    ],
                  ),
                ),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            for (final section in MagmaSection.values)
              _SectionList(section: section),
          ],
        ),
      ),
    );
  }
}

class _SectionList extends StatefulWidget {
  const _SectionList({required this.section});

  final MagmaSection section;

  @override
  State<_SectionList> createState() => _SectionListState();
}

class _SectionListState extends State<_SectionList>
    with AutomaticKeepAliveClientMixin {
  late MagmaFeed _feed = savedMagmaFeed(widget.section);
  bool _loading = true;
  bool _fetching = false;
  String _error = '';
  final Set<int> _revealed = {};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_fetching) return;
    _fetching = true;
    if (!_loading) setState(() => _loading = true);
    try {
      final feed = await fetchMagmaFeed(widget.section);
      if (!mounted) return;
      setState(() {
        _feed = feed;
        _error = '';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException && e.statusCode >= 500
            ? 'Data geologi dari server belum bisa dimuat.'
            : apiErrorText(e);
        _loading = false;
      });
    } finally {
      _fetching = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final items = _feed.items;
    final groups = _groups(items);
    if (items.isEmpty && _loading) {
      return const Center(child: MotionSpinner());
    }
    return MotionRefresh(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        itemCount: groups.length + 1,
        itemBuilder: (context, i) {
          if (i > 0) {
            final card = _card(context, groups[i - 1]);
            if (i > 6) return card;
            return Reveal(
              animate: _revealed.add(i),
              delay: Duration(milliseconds: 45 * (i - 1)),
              child: card,
            );
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_feed.fetchedAt != null)
                  FreshnessBadge(
                    fetchedAt: _feed.fetchedAt,
                    stale: _feed.stale,
                  ),
                const MagmaAttribution(),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Center(
                      child: Column(
                        children: [
                          Text(
                            _error.isEmpty ? AppStrings.magmaEmpty : _error,
                            textAlign: TextAlign.center,
                          ),
                          if (_error.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: _load,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Coba lagi'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

Widget _card(BuildContext context, List<MagmaItem> items) {
  final item = items.first;
  return switch (item.kind) {
    MagmaKind.levels => MagmaLevelsCard(items: items),
    MagmaKind.stats => MagmaStatsCard(item: item),
    MagmaKind.highlight => MagmaHighlightCard(item: item),
    MagmaKind.vona => MagmaVonaCard(item: item),
    MagmaKind.report => MagmaReportCard(item: item),
    MagmaKind.press => MagmaPressCard(
      item: item,
      onRead: item.route.isEmpty ? null : () => openPressRelease(context, item),
    ),
    MagmaKind.cctv => MagmaCctvCard(item: item),
    MagmaKind.seismogram => MagmaSeismogramCard(item: item),
    MagmaKind.note => MagmaPanel(
      onTap: () => openMagmaDetail(context, item),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.title,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          const Icon(Icons.chevron_right, color: AppColors.textMuted),
        ],
      ),
    ),
  };
}

List<List<MagmaItem>> _groups(List<MagmaItem> items) {
  final levels = items.where((i) => i.kind == MagmaKind.levels).toList();
  return [
    if (levels.isNotEmpty) levels,
    for (final item in items)
      if (item.kind != MagmaKind.levels) [item],
  ];
}
