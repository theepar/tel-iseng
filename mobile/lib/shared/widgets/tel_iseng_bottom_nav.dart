import 'package:flutter/material.dart';

import '../../core/strings/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/motion/motion.dart';

class TelIsengBottomNav extends StatelessWidget {
  const TelIsengBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTabSelected,
    required this.onCenterPressed,
    required this.onSettingsPressed,
  });

  final int currentIndex;
  final ValueChanged<int> onTabSelected;
  final VoidCallback onCenterPressed;
  final VoidCallback onSettingsPressed;

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.topCenter,
      children: [
        Container(
          padding: EdgeInsets.only(bottom: bottomPadding),
          decoration: const BoxDecoration(
            color: AppColors.surfaceWhite,
            boxShadow: [
              BoxShadow(
                color: Color(0x14000000),
                blurRadius: 12,
                offset: Offset(0, -3),
              ),
            ],
          ),
          child: SizedBox(
            height: 64,
            child: Row(
              children: [
                Expanded(
                  child: _NavItem(
                    icon: Icons.home_outlined,
                    activeIcon: Icons.home,
                    label: AppStrings.navHome,
                    selected: currentIndex == 0,
                    onTap: () => onTabSelected(0),
                  ),
                ),
                Expanded(
                  child: _NavItem(
                    icon: Icons.map_outlined,
                    activeIcon: Icons.map,
                    label: AppStrings.navEvacuation,
                    selected: currentIndex == 1,
                    onTap: () => onTabSelected(1),
                  ),
                ),
                const SizedBox(width: 72),
                Expanded(
                  child: _NavItem(
                    icon: Icons.forum_outlined,
                    activeIcon: Icons.forum,
                    label: AppStrings.navPosko,
                    selected: currentIndex == 2,
                    onTap: () => onTabSelected(2),
                  ),
                ),
                Expanded(
                  child: _NavItem(
                    icon: Icons.settings_outlined,
                    activeIcon: Icons.settings,
                    label: AppStrings.navSettings,
                    selected: currentIndex == 4,
                    onTap: onSettingsPressed,
                  ),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          top: -18,
          child: Semantics(
            button: true,
            label: AppStrings.centerHistorySemanticLabel,
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: currentIndex == 3
                    ? AppColors.primaryBlue.withValues(alpha: 0.22)
                    : Colors.transparent,
              ),
              child: Material(
                color: AppColors.primaryBlue,
                shape: const CircleBorder(),
                elevation: 4,
                shadowColor: const Color(0x400084FF),
                child: Pressable(
                  scale: 0.9,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onCenterPressed,
                    child: const SizedBox(
                      width: 60,
                      height: 60,
                      child: Icon(Icons.shield, color: Colors.white, size: 28),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.primaryBlue : AppColors.navInactive;
    return Pressable(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(selected ? activeIcon : icon, size: 22, color: color),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
