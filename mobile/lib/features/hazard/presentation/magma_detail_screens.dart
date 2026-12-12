part of 'magma_info_cards.dart';

const _detailLevelNames = {1: 'Normal', 2: 'Waspada', 3: 'Siaga', 4: 'Awas'};

Future<void> openMagmaDetail(BuildContext context, MagmaItem item) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => MagmaDetailScreen(item: item)),
    );

Future<void> openMagmaImage(BuildContext context, MagmaItem item) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => MagmaImageViewer(item: item)),
    );

Future<void> openPressRelease(BuildContext context, MagmaItem item) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PressReleaseScreen(item: item)),
    );

(IconData, Color) _detailStyle(MagmaItem item) => switch (item.kind) {
  MagmaKind.vona => (Icons.flight, MagmaVonaCard.codeColor(item.badge)),
  MagmaKind.report => (
    Icons.monitor_heart_outlined,
    magmaLevelColor(item.level),
  ),
  MagmaKind.highlight => MagmaHighlightCard.styleOf(item.badge),
  MagmaKind.press => (Icons.campaign_outlined, const Color(0xFFDC2626)),
  _ => (Icons.info_outline, AppColors.primaryBlue),
};

IconData _sectionIcon(String section) => switch (section) {
  'Visual' || 'Visual lainnya' => Icons.visibility_outlined,
  'Klimatologi' => Icons.cloud_outlined,
  'Kegempaan' => Icons.monitor_heart_outlined,
  _ => Icons.shield_outlined,
};

class MagmaDetailScreen extends StatefulWidget {
  const MagmaDetailScreen({super.key, required this.item});

  final MagmaItem item;

  @override
  State<MagmaDetailScreen> createState() => _MagmaDetailScreenState();
}

class _MagmaDetailScreenState extends State<MagmaDetailScreen> {
  final Set<int> _revealed = {};

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final (icon, color) = _detailStyle(item);
    final onColor = _onColor(color);
    final blocks = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 14),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (item.kind == MagmaKind.report && item.level > 0)
              _Chip(
                label:
                    'Level ${_roman[item.level]} · ${_detailLevelNames[item.level]}',
                color: color,
              ),
            if (item.kind == MagmaKind.vona && item.badge.isNotEmpty)
              _Chip(label: item.badge, color: color, icon: Icons.flight),
            if (item.subtitle.isNotEmpty)
              Text(
                item.subtitle,
                style: const TextStyle(fontSize: 12.5, color: _muted),
              ),
          ],
        ),
      ),
      if (item.sections.isNotEmpty)
        for (final (title, text) in item.sections)
          MagmaPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(_sectionIcon(title), size: 18, color: color),
                    const SizedBox(width: 8),
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SelectableText(
                  text,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.6,
                    color: _soft,
                  ),
                ),
              ],
            ),
          )
      else if (item.body.isNotEmpty)
        MagmaPanel(
          child: SelectableText(
            item.body,
            style: const TextStyle(fontSize: 14, height: 1.55, color: _soft),
          ),
        )
      else if (item.fields.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: Text(AppStrings.magmaEmpty)),
        ),
      if (item.imageUrl.isNotEmpty &&
          item.kind != MagmaKind.cctv &&
          item.kind != MagmaKind.seismogram)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: _ZoomPicture(url: item.imageUrl, title: item.name),
        ),
      if (item.fields.isNotEmpty) MagmaAllData(fields: item.fields),
      if (item.link.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _SourceButton(link: item.link),
        ),
      const MagmaAttribution(),
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 150,
            backgroundColor: color,
            foregroundColor: onColor,
            surfaceTintColor: Colors.transparent,
            flexibleSpace: FlexibleSpaceBar(
              titlePadding: const EdgeInsetsDirectional.only(
                start: 56,
                end: 16,
                bottom: 14,
              ),
              title: Text(
                item.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: onColor,
                ),
              ),
              background: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 56, 20, 0),
                  child: Hero(
                    tag: item,
                    child: Icon(
                      icon,
                      size: 64,
                      color: onColor.withValues(alpha: 0.28),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
            sliver: SliverList.builder(
              itemCount: blocks.length,
              itemBuilder: (context, i) => i < 6
                  ? Reveal(
                      animate: _revealed.add(i),
                      delay: Duration(milliseconds: 50 * i),
                      child: blocks[i],
                    )
                  : blocks[i],
            ),
          ),
        ],
      ),
    );
  }
}

class PressReleaseScreen extends StatefulWidget {
  const PressReleaseScreen({super.key, required this.item, this.load});

  final MagmaItem item;
  final Future<Map<String, dynamic>> Function(String route)? load;

  @override
  State<PressReleaseScreen> createState() => _PressReleaseScreenState();
}

class _PressReleaseScreenState extends State<PressReleaseScreen> {
  late Future<Map<String, dynamic>> _text = _load();

  Future<Map<String, dynamic>> _load() =>
      (widget.load ?? fetchPressDetail)(widget.item.route);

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
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 32),
        children: [
          if (item.imageUrl.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Hero(
                tag: item,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: _NetworkPicture(url: item.imageUrl),
                  ),
                ),
              ),
            ),
          Reveal(
            child: Text(
              item.title,
              style: const TextStyle(
                fontSize: 17,
                height: 1.35,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Reveal(
            delay: const Duration(milliseconds: 60),
            child: Text(
              item.subtitle,
              style: const TextStyle(fontSize: 12, color: _muted),
            ),
          ),
          const SizedBox(height: 14),
          FutureBuilder<Map<String, dynamic>>(
            future: _text,
            builder: (context, snapshot) {
              final Widget child;
              if (snapshot.connectionState != ConnectionState.done) {
                child = const Padding(
                  key: ValueKey('loading'),
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: MotionSpinner()),
                );
              } else if (snapshot.hasError) {
                child = Column(
                  key: const ValueKey('error'),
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
              } else {
                child = KeyedSubtree(
                  key: const ValueKey('text'),
                  child: MagmaPressDetail(data: snapshot.data ?? const {}),
                );
              }
              return AnimatedSwitcher(
                duration: Motion.d(const Duration(milliseconds: 240)),
                switchInCurve: Curves.easeOutCubic,
                child: child,
              );
            },
          ),
          const SizedBox(height: 16),
          if (item.link.isNotEmpty) _SourceButton(link: item.link),
          const MagmaAttribution(),
        ],
      ),
    );
  }
}

class MagmaImageViewer extends StatefulWidget {
  const MagmaImageViewer({super.key, required this.item});

  final MagmaItem item;

  @override
  State<MagmaImageViewer> createState() => _MagmaImageViewerState();
}

class _MagmaImageViewerState extends State<MagmaImageViewer>
    with SingleTickerProviderStateMixin {
  static const double _zoomedScale = 3;

  final _transform = TransformationController();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: Motion.d(const Duration(milliseconds: 240)),
  );
  Animation<Matrix4>? _tween;
  Offset _tapAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      final tween = _tween;
      if (tween != null) _transform.value = tween.value;
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    final zoomedIn = _transform.value.getMaxScaleOnAxis() > 1.05;
    final end = zoomedIn
        ? Matrix4.identity()
        : Matrix4.translationValues(
                -_tapAt.dx * (_zoomedScale - 1),
                -_tapAt.dy * (_zoomedScale - 1),
                0,
              ) *
              Matrix4.diagonal3Values(_zoomedScale, _zoomedScale, 1);
    _tween = Matrix4Tween(
      begin: _transform.value,
      end: end,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            if (item.subtitle.isNotEmpty)
              Text(
                item.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTapDown: (d) => _tapAt = d.localPosition,
              onDoubleTap: _toggleZoom,
              child: InteractiveViewer(
                transformationController: _transform,
                maxScale: 6,
                child: Center(
                  child: Hero(
                    tag: item,
                    child: _NetworkPicture(
                      url: item.imageUrl,
                      fit: BoxFit.contain,
                      full: true,
                      placeholder: _NetworkPicture(
                        url: item.imageUrl,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (item.fields.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.45,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                child: MagmaAllData(fields: item.fields),
              ),
            ),
          const SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text(
                AppStrings.magmaImageHint,
                style: TextStyle(fontSize: 12, color: Colors.white54),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
