import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../../core/models/models.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../shared/widgets/place_card.dart';
import '../../../core/motion/motion.dart';

const closureColor = Color(0xFFC2410C);

const closureKinds = ['blocked', 'flood', 'landslide', 'lahar', 'debris'];

String closureKindLabel(String kind) => switch (kind) {
  'flood' => AppStrings.closureFlood,
  'landslide' => AppStrings.closureLandslide,
  'lahar' => AppStrings.closureLahar,
  'debris' => AppStrings.closureDebris,
  _ => AppStrings.closureBlocked,
};

IconData closureKindIcon(String kind) => switch (kind) {
  'flood' => Icons.flood,
  'landslide' => Icons.landslide,
  'lahar' => Icons.water,
  'debris' => Icons.construction,
  _ => Icons.block,
};

class ClosureLayer extends StatelessWidget {
  const ClosureLayer({
    super.key,
    required this.closures,
    required this.onSelect,
    this.selectedId,
  });

  final List<RoadClosure> closures;
  final ValueChanged<RoadClosure> onSelect;
  final String? selectedId;

  @override
  Widget build(BuildContext context) {
    return MarkerLayer(
      rotate: true,
      markers: [
        for (final c in closures)
          Marker(
            point: c.point,
            width: ClosureMarker.extent(c.level),
            height: ClosureMarker.extent(c.level),
            child: ClosureMarker(
              closure: c,
              selected: c.id == selectedId,
              onTap: () => onSelect(c),
            ),
          ),
      ],
    );
  }
}

String closureLevelLabel(int level) => switch (level) {
  3 => AppStrings.closureStrong,
  2 => AppStrings.closureConfirmed,
  _ => AppStrings.closureUnconfirmed,
};

class ClosureMarker extends StatelessWidget {
  const ClosureMarker({
    super.key,
    required this.closure,
    required this.onTap,
    this.selected = false,
  });

  final RoadClosure closure;
  final VoidCallback onTap;
  final bool selected;

  static double size(int level) => switch (level) {
    3 => 40,
    2 => 36,
    _ => 32,
  };

  static double extent(int level) => size(level) + 8;

  @override
  Widget build(BuildContext context) {
    final level = closure.level;
    final side = size(level);
    final fill = level == 1
        ? closureColor.withValues(alpha: 0.75)
        : closureColor;
    final count = closure.confirmations > 99
        ? '99+'
        : '${closure.confirmations}';
    return Semantics(
      button: true,
      label: '${closureKindLabel(closure.kind)}. ${closureLevelLabel(level)}',
      child: GestureDetector(
        onTap: onTap,
        child: Pressable(
          scale: 0.85,
          child: Stack(
            children: [
              Center(
                child: Container(
                  width: side,
                  height: side,
                  decoration: BoxDecoration(
                    color: selected ? Colors.white : fill,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selected ? closureColor : Colors.white,
                      width: 2,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: AppColors.shadow,
                        blurRadius: 8,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Icon(
                    closureKindIcon(closure.kind),
                    size: side * 0.53,
                    color: selected ? closureColor : Colors.white,
                  ),
                ),
              ),
              if (level >= 2)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 16),
                    height: 16,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: closureColor),
                    ),
                    child: Text(
                      count,
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(
                        fontSize: 9.5,
                        height: 1,
                        fontWeight: FontWeight.w800,
                        color: closureColor,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ClosurePeekCard extends StatelessWidget {
  const ClosurePeekCard({
    super.key,
    required this.closure,
    required this.onVote,
    this.busy = false,
  });

  final RoadClosure closure;
  final ValueChanged<bool> onVote;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final updated = DateTime.fromMillisecondsSinceEpoch(
      closure.updatedAt * 1000,
    );
    return PlaceCard(
      title: closureKindLabel(closure.kind),
      lines: [
        '${closure.confirmations} ${AppStrings.closureAgree.toLowerCase()} · '
            '${closure.clears} ${AppStrings.closureDisagree.toLowerCase()} · '
            '${formatAgo(updated)}',
        closureLevelLabel(closure.level),
        if (closure.expiresAt > 0)
          '${AppStrings.closureUntil} ${formatClock(DateTime.fromMillisecondsSinceEpoch(closure.expiresAt * 1000))}',
        AppStrings.closureAsk,
      ],
      actions: [
        OutlinedButton(
          onPressed: busy ? null : () => onVote(false),
          child: const Text(AppStrings.closureDisagree),
        ),
        FilledButton(
          onPressed: busy ? null : () => onVote(true),
          child: const Text(AppStrings.closureAgree),
        ),
      ],
    );
  }
}

Future<String?> showClosureKindSheet(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    sheetAnimationStyle: Motion.instance.overlayStyle,
    useRootNavigator: true,
    backgroundColor: AppColors.surfaceWhite,
    builder: (context) => Reveal(
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 18, 20, 6),
                child: Text(
                  AppStrings.closureReportTitle,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Text(
                  AppStrings.closureReportHint,
                  style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                ),
              ),
              for (final kind in closureKinds)
                ListTile(
                  leading: Icon(closureKindIcon(kind), color: closureColor),
                  title: Text(closureKindLabel(kind)),
                  onTap: () => Navigator.pop(context, kind),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
