import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/platform/maps_launcher.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_text.dart';
import '../../../shared/widgets/freshness_badge.dart';
import '../../../shared/widgets/magma_attribution.dart';
import '../data/magma_feed.dart';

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
            tabs: [
              for (final section in MagmaSection.values)
                Tab(text: _sectionLabels[section]),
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
    if (items.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        itemCount: items.length + 1,
        itemBuilder: (context, i) {
          if (i > 0) return MagmaItemCard(item: items[i - 1]);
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

class MagmaItemCard extends StatefulWidget {
  const MagmaItemCard({super.key, required this.item});

  final MagmaItem item;

  @override
  State<MagmaItemCard> createState() => _MagmaItemCardState();
}

class _MagmaItemCardState extends State<MagmaItemCard> {
  static const _previewLines = 5;
  bool _open = false;

  Future<void> _openLink() async {
    if (await openWebLink(widget.item.link)) return;
    await Clipboard.setData(ClipboardData(text: widget.item.link));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text(AppStrings.magmaLinkCopied)));
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Card(
      color: AppColors.surfaceWhite,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: item.body.isEmpty ? null : () => setState(() => _open = !_open),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (item.imageUrl.isNotEmpty)
              Image.network(
                item.imageUrl,
                height: 180,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox(
                  height: 60,
                  child: Icon(Icons.broken_image_outlined),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (item.subtitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        item.subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  if (item.body.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        item.body,
                        maxLines: _open ? null : _previewLines,
                        overflow: _open ? null : TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  if (item.link.isNotEmpty || item.route.isNotEmpty)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: 4,
                        children: [
                          if (item.route.isNotEmpty)
                            FilledButton.tonalIcon(
                              onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      PressReleaseScreen(item: item),
                                ),
                              ),
                              icon: const Icon(
                                Icons.article_outlined,
                                size: 16,
                              ),
                              label: const Text(AppStrings.magmaRead),
                            ),
                          if (item.link.isNotEmpty)
                            TextButton.icon(
                              onPressed: _openLink,
                              icon: const Icon(Icons.open_in_new, size: 16),
                              label: const Text(AppStrings.magmaOpenSource),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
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
