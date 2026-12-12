import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/platform/maps_launcher.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../data/magma_feed.dart';
import '../data/magma_map.dart';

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
    return Container(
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
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 14,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final r in rows)
                    if (r.count > 0)
                      Expanded(
                        flex: r.count,
                        child: ColoredBox(color: magmaLevelColor(r.level)),
                      ),
                ],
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
                Text(
                  '${item.count}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  open ? Icons.expand_less : Icons.expand_more,
                  color: _muted,
                ),
              ],
            ),
          ),
        ),
        if (open)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final name in item.names)
                    _Chip(label: name, color: magmaLevelColor(item.level)),
                ],
              ),
            ),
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
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w900,
                color: _ink,
              ),
            ),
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

  (IconData, Color) get _style => switch (item.badge) {
    'lapsus' => (Icons.campaign, const Color(0xFFDC2626)),
    'gerakan-tanah' => (Icons.landslide, const Color(0xFFB45309)),
    _ => (Icons.travel_explore, const Color(0xFF7C3AED)),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _style;
    return MagmaPanel(
      onTap: item.link.isEmpty ? null : () => openMagmaLink(context, item.link),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(icon, color: color),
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
          if (item.link.isNotEmpty)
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
              style: const TextStyle(fontSize: 13, height: 1.45, color: _soft),
            ),
          ],
          if (item.link.isNotEmpty) _SourceButton(link: item.link),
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

  static IconData _icon(String section) => switch (section) {
    'Visual' => Icons.visibility_outlined,
    'Kegempaan' => Icons.monitor_heart_outlined,
    _ => Icons.shield_outlined,
  };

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
                Icon(_icon(title), size: 16, color: AppColors.primaryBlue),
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
              style: const TextStyle(fontSize: 13, height: 1.45, color: _soft),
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
          if (_open && item.link.isNotEmpty) _SourceButton(link: item.link),
        ],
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

void _zoom(BuildContext context, String url, String title) {
  showDialog<void>(
    context: context,
    builder: (context) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: AppStrings.close,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
            Expanded(
              child: InteractiveViewer(
                maxScale: 6,
                child: Center(
                  child: _NetworkPicture(url: url, fit: BoxFit.contain),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class MagmaCctvCard extends StatelessWidget {
  const MagmaCctvCard({super.key, required this.item});

  final MagmaItem item;

  @override
  Widget build(BuildContext context) {
    return MagmaPanel(
      padding: EdgeInsets.zero,
      onTap: item.imageUrl.isEmpty
          ? null
          : () => _zoom(context, item.imageUrl, item.name),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: _NetworkPicture(url: item.imageUrl),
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
      onTap: item.imageUrl.isEmpty
          ? null
          : () => _zoom(context, item.imageUrl, item.name),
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
            child: SizedBox(
              height: 170,
              child: _NetworkPicture(url: item.imageUrl, fit: BoxFit.contain),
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
            AspectRatio(
              aspectRatio: 16 / 9,
              child: _NetworkPicture(url: item.imageUrl),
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
