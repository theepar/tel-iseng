import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/strings/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/motion/motion.dart';

class TelIsengBottomNav extends StatelessWidget {
  static const _barHeight = 64.0;
  static const _logoTop = -18.0;
  static const _logoPadding = 5.0;
  static const logoSize = 60.0;
  static const logoCenterFromBottom =
      _barHeight - _logoTop - _logoPadding - logoSize / 2;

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
            height: _barHeight,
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
          top: _logoTop,
          child: Semantics(
            button: true,
            label: AppStrings.centerHistorySemanticLabel,
            child: _BroadcastHalo(
              active: currentIndex == 3,
              child: Padding(
                padding: const EdgeInsets.all(_logoPadding),
                child: Material(
                  color: SiagaLogo.blue,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  elevation: 4,
                  shadowColor: const Color(0x400084FF),
                  child: Pressable(
                    scale: 0.9,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: onCenterPressed,
                      child: const SiagaLogo(size: logoSize),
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

class _BroadcastHalo extends StatefulWidget {
  const _BroadcastHalo({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<_BroadcastHalo> createState() => _BroadcastHaloState();
}

class _BroadcastHaloState extends State<_BroadcastHalo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  bool get _inTest => WidgetsBinding.instance.runtimeType.toString().contains(
    'TestWidgetsFlutterBinding',
  );

  @override
  void initState() {
    super.initState();
    Motion.instance.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _BroadcastHalo oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    Motion.instance.removeListener(_sync);
    _wave.dispose();
    super.dispose();
  }

  void _sync() {
    if (!mounted) return;
    final run =
        widget.active &&
        !_inTest &&
        Motion.instance.enabled &&
        TickerMode.valuesOf(context).enabled;
    if (run && !_wave.isAnimating) {
      _wave.repeat();
    } else if (!run && _wave.isAnimating) {
      _wave.stop();
      _wave.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _BroadcastPainter(wave: _wave, active: widget.active),
      child: widget.child,
    );
  }
}

class _BroadcastPainter extends CustomPainter {
  _BroadcastPainter({required this.wave, required this.active})
    : super(repaint: wave);

  static const _rings = 3;
  static const _reach = 0.62;

  final AnimationController wave;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    if (!active) return;
    final center = size.center(Offset.zero);
    final base = size.shortestSide / 2;
    canvas.drawCircle(
      center,
      base,
      Paint()..color = AppColors.primaryBlue.withValues(alpha: 0.22),
    );
    if (!wave.isAnimating) return;
    for (var i = 0; i < _rings; i++) {
      final t = (wave.value + i / _rings) % 1.0;
      final eased = Curves.easeOutCubic.transform(t);
      final radius = base + base * _reach * eased;
      final fade = math.pow(1 - t, 1.6).toDouble();
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = AppColors.primaryBlue.withValues(alpha: 0.14 * fade),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4 * (1 - t) + 0.6
          ..color = const Color(0xFF4DA8FF).withValues(alpha: 0.75 * fade),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BroadcastPainter old) => old.active != active;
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
            AnimatedScale(
              scale: selected ? 1.18 : 1,
              duration: Motion.selectionDuration,
              curve: Curves.easeOutBack,
              child: Icon(selected ? activeIcon : icon, size: 22, color: color),
            ),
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

class SiagaLogo extends StatelessWidget {
  const SiagaLogo({super.key, required this.size});

  static const blue = Color(0xFF006CEB);
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: const CustomPaint(painter: _AppLogoPainter()),
  );
}

class _AppLogoPainter extends CustomPainter {
  const _AppLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 400, size.height / 400);

    // Layered terrain
    final terrainBack = Path()
      ..moveTo(0, 344)
      ..cubicTo(35, 329, 62, 323, 101, 332)
      ..cubicTo(135, 342, 161, 304, 195, 325)
      ..cubicTo(232, 343, 268, 291, 304, 302)
      ..cubicTo(338, 313, 356, 339, 400, 316)
      ..lineTo(400, 400)
      ..lineTo(0, 400)
      ..close();
    canvas.drawPath(terrainBack, Paint()..color = const Color(0xFF0062D4));

    final terrainFront = Path()
      ..moveTo(0, 323)
      ..cubicTo(31, 306, 49, 300, 65, 305)
      ..cubicTo(99, 315, 139, 345, 178, 355)
      ..cubicTo(212, 366, 265, 345, 300, 329)
      ..cubicTo(334, 313, 345, 308, 366, 323)
      ..lineTo(400, 335)
      ..lineTo(400, 400)
      ..lineTo(0, 400)
      ..close();
    canvas.drawPath(terrainFront, Paint()..color = const Color(0xFF064783));

    // Safe-point pin
    final pinOuter = Path()
      ..moveTo(200, 40)
      ..cubicTo(127, 40, 68, 98, 68, 172)
      ..cubicTo(68, 229, 102, 264, 138, 306)
      ..lineTo(193, 367)
      ..quadraticBezierTo(200, 374, 207, 367)
      ..lineTo(262, 306)
      ..cubicTo(298, 264, 331, 229, 331, 172)
      ..cubicTo(331, 98, 273, 40, 200, 40)
      ..close();
    canvas.drawPath(pinOuter, Paint()..color = Colors.white);

    final pinInner = Path()
      ..moveTo(200, 74)
      ..cubicTo(144, 74, 99, 120, 99, 176)
      ..cubicTo(99, 233, 144, 280, 200, 280)
      ..cubicTo(256, 280, 301, 233, 301, 176)
      ..cubicTo(301, 120, 256, 74, 200, 74)
      ..close();
    canvas.drawPath(pinInner, Paint()..color = const Color(0xFF0458C8));

    // Mountain
    final mountain = Path()
      ..moveTo(115, 196)
      ..lineTo(192, 107)
      ..quadraticBezierTo(198, 100, 204, 107)
      ..lineTo(228, 139)
      ..quadraticBezierTo(231, 142, 236, 139)
      ..lineTo(244, 134)
      ..quadraticBezierTo(249, 130, 253, 137)
      ..lineTo(287, 183)
      ..quadraticBezierTo(290, 189, 284, 186)
      ..lineTo(250, 163)
      ..quadraticBezierTo(246, 158, 242, 164)
      ..lineTo(231, 179)
      ..quadraticBezierTo(228, 184, 223, 181)
      ..lineTo(203, 168)
      ..quadraticBezierTo(198, 165, 194, 168)
      ..lineTo(166, 185)
      ..quadraticBezierTo(145, 185, 119, 200)
      ..quadraticBezierTo(112, 203, 115, 196)
      ..close();
    canvas.drawPath(mountain, Paint()..color = Colors.white);

    // Wave
    final wave = Path()
      ..moveTo(127, 218)
      ..cubicTo(151, 200, 173, 201, 197, 211)
      ..cubicTo(225, 224, 249, 232, 273, 212)
      ..quadraticBezierTo(282, 206, 280, 218)
      ..cubicTo(275, 235, 253, 248, 229, 245)
      ..cubicTo(207, 243, 188, 229, 170, 227)
      ..cubicTo(156, 224, 144, 229, 135, 235)
      ..cubicTo(125, 240, 118, 225, 127, 218)
      ..close();
    canvas.drawPath(wave, Paint()..color = const Color(0xFF20B6F6));

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
