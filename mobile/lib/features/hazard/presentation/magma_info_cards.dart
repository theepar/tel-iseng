import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/motion/motion.dart';
import '../../../core/platform/maps_launcher.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_text.dart';
import '../../../shared/widgets/magma_attribution.dart';
import '../data/magma_feed.dart';
import '../data/magma_map.dart';

part 'magma_detail_screens.dart';

const _ink = AppColors.textPrimary;
const _soft = AppColors.textSecondary;
const _muted = AppColors.textMuted;
const _line = Color(0xFFE8EDF3);

const _levelNames = {1: 'Normal', 2: 'Waspada', 3: 'Siaga', 4: 'Awas'};
const _roman = {1: 'I', 2: 'II', 3: 'III', 4: 'IV'};

Color _onColor(Color c) => c.computeLuminance() > 0.35 ? _ink : Colors.white;

Future<void> openMagmaLink(BuildContext context, String link) async {
  final messenger = ScaffoldMessenger.of(context);
  if (await openWebLink(link)) return;
  await Clipboard.setData(ClipboardData(text: link));
  messenger.showSnackBar(
    const SnackBar(content: Text(AppStrings.magmaLinkCopied)),
  );
}

class MagmaPanel extends StatelessWidget {
  const MagmaPanel({
    super.key,
    required this.child,
    this.accent,
    this.onTap,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final Color? accent;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      enabled: onTap != null,
      scale: 0.985,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: AppColors.surfaceWhite,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _line),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0D0F172A),
              blurRadius: 14,
              offset: Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: accent == null
                    ? null
                    : Border(left: BorderSide(color: accent!, width: 5)),
              ),
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, this.color = _muted, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelBadge extends StatelessWidget {
  const _LevelBadge({required this.level});

  final int level;

  @override
  Widget build(BuildContext context) {
    final color = magmaLevelColor(level);
    return Container(
      width: 42,
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(13),
      ),
      child: FittedBox(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Text(
            _roman[level] ?? '-',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w900,
              color: _onColor(color),
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceButton extends StatelessWidget {
  const _SourceButton({required this.link});

  final String link;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: TextButton.icon(
        onPressed: () => openMagmaLink(context, link),
        icon: const Icon(Icons.open_in_new, size: 16),
        label: const Text(AppStrings.magmaOpenSource),
      ),
    );
  }
}

class _CountUp extends StatelessWidget {
  const _CountUp({required this.value, required this.style});

  final int value;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    if (!Motion.instance.enabled) return Text('$value', style: style);
    return TweenAnimationBuilder<int>(
      tween: IntTween(begin: 0, end: value),
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeOutCubic,
      builder: (context, n, _) => Text('$n', style: style),
    );
  }
}

class MagmaLevelsCard extends StatefulWidget {
  const MagmaLevelsCard({super.key, required this.items});

  final List<MagmaItem> items;

  @override
  State<MagmaLevelsCard> createState() => _MagmaLevelsCardState();
}

class _MagmaLevelsCardState extends State<MagmaLevelsCard> {
  int _open = 0;

  @override
  Widget build(BuildContext context) {
    final rows = [...widget.items]..sort((a, b) => b.level.compareTo(a.level));
    final total = rows.fold<int>(0, (sum, i) => sum + i.count);
    return MagmaPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Status gunung api',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
          Text(
            '$total gunung api dipantau PVMBG',
            style: const TextStyle(fontSize: 12.5, color: _muted),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) => TweenAnimationBuilder<double>(
              tween: Tween(begin: Motion.instance.enabled ? 0 : 1, end: 1),
              duration: Motion.d(const Duration(milliseconds: 700)),
              curve: Curves.easeOutCubic,
              builder: (context, t, child) => ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: t,
                  child: child,
                ),
              ),
              child: SizedBox(
                width: box.maxWidth,
                height: 14,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final r in rows)
                      if (r.count > 0)
                        Expanded(
                          flex: r.count,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(() => _open = r.level),
                            child: AnimatedContainer(
                              duration: Motion.selectionDuration,
                              color: magmaLevelColor(r.level).withValues(
                                alpha: _open == 0 || _open == r.level
                                    ? 1
                                    : 0.35,
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          for (final r in rows) _row(r),
        ],
      ),
    );
  }

  Widget _row(MagmaItem item) {
    final open = _open == item.level;
    return Column(
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: item.names.isEmpty
              ? null
              : () => setState(() => _open = open ? 0 : item.level),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                _LevelBadge(level: item.level),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _levelNames[item.level] ?? item.title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                ),
                _CountUp(
                  value: item.count,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                const SizedBox(width: 6),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: Motion.selectionDuration,
                  curve: Curves.easeOutCubic,
                  child: const Icon(Icons.expand_more, color: _muted),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: Motion.d(const Duration(milliseconds: 260)),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: open
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final name in item.names)
                          _Chip(
                            label: name,
                            color: magmaLevelColor(item.level),
                          ),
                      ],
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class MagmaStatsCard extends StatelessWidget {
  const MagmaStatsCard({super.key, required this.item});

  final MagmaItem item;

  static const _icons = [
    (Icons.description_outlined, AppColors.primaryBlue),
    (Icons.volcano, Color(0xFFDC2626)),
    (Icons.flight, Color(0xFFD97706)),
  ];

  @override
  Widget build(BuildContext context) {
    return MagmaPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final (i, (label, value)) in item.sections.indexed) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: _tile(label, value, _icons[i % _icons.length])),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _tile(String label, String value, (IconData, Color) style) {
    final (icon, color) = style;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 20),
          FittedBox(
            child: () {
              const style = TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w900,
                color: _ink,
              );
              final n = int.tryParse(value);
              return n == null
                  ? Text(value, style: style)
                  : _CountUp(value: n, style: style);
            }(),
          ),
          FittedBox(
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: _soft),
            ),
          ),
        ],
      ),
    );
  }
}

class MagmaHighlightCard extends StatelessWidget {
  const MagmaHighlightCard({super.key, required this.item});

  final MagmaItem item;

  static (IconData, Color) styleOf(String badge) => switch (badge) {
    'lapsus' => (Icons.campaign, const Color(0xFFDC2626)),
    'gerakan-tanah' => (Icons.landslide, const Color(0xFFB45309)),
    _ => (Icons.travel_explore, const Color(0xFF7C3AED)),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, color) = styleOf(item.badge);
    return MagmaPanel(
      onTap: () => openMagmaDetail(context, item),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Hero(
            tag: item,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: color),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.body,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.subtitle,
                  style: const TextStyle(fontSize: 12, color: _muted),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: _muted),
        ],
      ),
    );
  }
}

class MagmaVonaCard extends StatelessWidget {
  const MagmaVonaCard({super.key, required this.item});

  final MagmaItem item;

  static Color codeColor(String code) => switch (code.toUpperCase()) {
    'RED' => const Color(0xFFDC2626),
    'ORANGE' => const Color(0xFFEA580C),
    'YELLOW' => const Color(0xFFCA8A04),
    'GREEN' => const Color(0xFF16A34A),
    _ => _muted,
  };

  @override
  Widget build(BuildContext context) {
    final color = codeColor(item.badge);
    return MagmaPanel(
      accent: color,
      onTap: () => openMagmaDetail(context, item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ),
              if (item.badge.isNotEmpty)
                _Chip(label: item.badge, color: color, icon: Icons.flight),
            ],
          ),
          Text(
            item.subtitle,
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
          if (item.body.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              item.body,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, height: 1.45, color: _soft),
            ),
          ],
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              AppStrings.magmaViewDetail,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryBlue,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MagmaReportCard extends StatefulWidget {
  const MagmaReportCard({super.key, required this.item});

  final MagmaItem item;

  @override
  State<MagmaReportCard> createState() => _MagmaReportCardState();
}

class _MagmaReportCardState extends State<MagmaReportCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final color = magmaLevelColor(item.level);
    final shown = _open ? item.sections : item.sections.take(1).toList();
    return MagmaPanel(
      accent: color,
      onTap: item.sections.isEmpty
          ? null
          : () => setState(() => _open = !_open),
      child: AnimatedSize(
        duration: Motion.d(const Duration(milliseconds: 260)),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _LevelBadge(level: item.level),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      Text(
                        item.subtitle,
                        style: const TextStyle(fontSize: 12, color: _muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            for (final (title, text) in shown) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    _sectionIcon(title),
                    size: 16,
                    color: AppColors.primaryBlue,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                text,
                maxLines: _open ? null : 3,
                overflow: _open ? null : TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: _soft,
                ),
              ),
            ],
            if (item.sections.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _open ? 'Tutup' : 'Baca selengkapnya',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryBlue,
                  ),
                ),
              ),
            if (_open)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => openMagmaDetail(context, item),
                  icon: const Icon(Icons.article_outlined, size: 16),
                  label: const Text(AppStrings.magmaViewDetail),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NetworkPicture extends StatelessWidget {
  const _NetworkPicture({required this.url, this.fit = BoxFit.cover});

  final String url;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    return Image.network(
      url,
      fit: fit,
      loadingBuilder: (context, child, progress) => progress == null
          ? child
          : const ColoredBox(
              color: Color(0xFFF1F5F9),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
      errorBuilder: (_, _, _) => const ColoredBox(
        color: Color(0xFFF1F5F9),
        child: Center(
          child: Icon(Icons.broken_image_outlined, color: _muted, size: 32),
        ),
      ),
    );
  }
}

class MagmaCctvCard extends StatelessWidget {
  const MagmaCctvCard({super.key, required this.item});

  final MagmaItem item;

  @override
  Widget build(BuildContext context) {
    return MagmaPanel(
      padding: EdgeInsets.zero,
      onTap: item.imageUrl.isEmpty ? null : () => openMagmaImage(context, item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Hero(
            tag: item,
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: _NetworkPicture(url: item.imageUrl),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Row(
              children: [
                const Icon(Icons.videocam, color: AppColors.primaryBlue),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      Text(
                        item.subtitle,
                        style: const TextStyle(fontSize: 12, color: _muted),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.zoom_in, color: _muted),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class MagmaSeismogramCard extends StatelessWidget {
  const MagmaSeismogramCard({super.key, required this.item});

  final MagmaItem item;

  @override
  Widget build(BuildContext context) {
    return MagmaPanel(
      onTap: item.imageUrl.isEmpty ? null : () => openMagmaImage(context, item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.graphic_eq, color: AppColors.primaryBlue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ),
              _Chip(label: item.subtitle, color: AppColors.primaryBlue),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Hero(
              tag: item,
              child: SizedBox(
                height: 170,
                child: _NetworkPicture(url: item.imageUrl, fit: BoxFit.contain),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MagmaPressCard extends StatelessWidget {
  const MagmaPressCard({super.key, required this.item, this.onRead});

  final MagmaItem item;
  final VoidCallback? onRead;

  @override
  Widget build(BuildContext context) {
    return MagmaPanel(
      padding: EdgeInsets.zero,
      onTap:
          onRead ??
          (item.link.isEmpty ? null : () => openMagmaLink(context, item.link)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (item.imageUrl.isNotEmpty)
            Hero(
              tag: item,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _NetworkPicture(url: item.imageUrl),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (item.badge.isNotEmpty)
                      _Chip(
                        label: item.badge,
                        color: const Color(0xFFDC2626),
                        icon: Icons.volcano,
                      ),
                    Text(
                      item.time,
                      style: const TextStyle(fontSize: 12, color: _muted),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  item.title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 4,
                    children: [
                      if (onRead != null)
                        FilledButton.tonalIcon(
                          onPressed: onRead,
                          icon: const Icon(Icons.article_outlined, size: 16),
                          label: const Text(AppStrings.magmaRead),
                        ),
                      if (item.link.isNotEmpty)
                        TextButton.icon(
                          onPressed: () => openMagmaLink(context, item.link),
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
    );
  }
}
