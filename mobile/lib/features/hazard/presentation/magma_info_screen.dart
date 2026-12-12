import 'dart:async';

import 'package:flutter/material.dart';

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
  String _error = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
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
        _error = apiErrorText(e);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final items = _feed.items;
    final groups = _groups(items);
    if (items.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        itemCount: groups.length + 1,
        itemBuilder: (context, i) {
          if (i > 0) return _card(context, groups[i - 1]);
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
                      child: Text(
                        _error.isEmpty ? AppStrings.magmaEmpty : _error,
                        textAlign: TextAlign.center,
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
      onRead: item.route.isEmpty
          ? null
          : () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PressReleaseScreen(item: item),
              ),
            ),
    ),
    MagmaKind.cctv => MagmaCctvCard(item: item),
    MagmaKind.seismogram => MagmaSeismogramCard(item: item),
    MagmaKind.note => MagmaPanel(child: Text(item.title)),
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

class PressReleaseScreen extends StatefulWidget {
  const PressReleaseScreen({super.key, required this.item, this.load});

  final MagmaItem item;
  final Future<String> Function(String route)? load;

  @override
  State<PressReleaseScreen> createState() => _PressReleaseScreenState();
}

class _PressReleaseScreenState extends State<PressReleaseScreen> {
  late Future<String> _text = _load();

  Future<String> _load() => (widget.load ?? fetchPressText)(widget.item.route);

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Scaffold(
      backgroundColor: AppColors.surfaceWhite,
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        title: const Text(AppStrings.magmaPressTab),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
        children: [
          Text(
            item.title,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            item.subtitle,
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 14),
          FutureBuilder<String>(
            future: _text,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Column(
                  children: [
                    Text(apiErrorText(snapshot.error!)),
                    TextButton(
                      onPressed: () => setState(() {
                        _text = _load();
                      }),
                      child: const Text(AppStrings.forumRetry),
                    ),
                  ],
                );
              }
              final text = snapshot.data ?? '';
              return SelectableText(
                text.isEmpty ? AppStrings.magmaEmpty : text,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: AppColors.textSecondary,
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          const MagmaAttribution(),
        ],
      ),
    );
  }
}
