import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/accessibility/accessibility.dart';
import '../models/hazard_style.dart';
import '../models/hazard_summary.dart';

/// Map marker for a hazard with concentric radar-pulse ripples and an animated
/// disaster-specific icon (erupting lava, seismic tremor, sliding debris, or
/// surging tsunami wave).
class HazardPin extends StatefulWidget {
  const HazardPin({super.key, required this.hazard, this.selected = false});

  final HazardSummary hazard;
  final bool selected;

  @override
  State<HazardPin> createState() => _HazardPinState();
}

class _HazardPinState extends State<HazardPin>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  bool get _inTest => WidgetsBinding.instance.runtimeType.toString().contains(
    'TestWidgetsFlutterBinding',
  );

  @override
  void initState() {
    super.initState();
    Motion.instance.addListener(_syncAnimation);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void dispose() {
    Motion.instance.removeListener(_syncAnimation);
    _pulse.dispose();
    super.dispose();
  }

  void _syncAnimation() {
    if (!mounted) return;
    final shouldRun =
        !_inTest &&
        Motion.instance.enabled &&
        TickerMode.valuesOf(context).enabled;
    if (shouldRun && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!shouldRun && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  static Color _volcanoColor(HazardSummary hazard) {
    final scale = hazard.scaleValue.toLowerCase();
    final region = hazard.regionLabel.toLowerCase();
    if (scale == 'level i' || region.contains('normal')) {
      return const Color(0xFF16A34A); // Level I - Normal
    }
    if (scale == 'level ii' || region.contains('waspada')) {
      return const Color(0xFFEAB308); // Level II - Waspada
    }
    if (scale == 'level iii' || region.contains('siaga')) {
      return const Color(0xFFF97316); // Level III - Siaga
    }
    return AppColors.iconRed; // Level IV - Awas / Erupsi
  }

  @override
  Widget build(BuildContext context) {
    final color = Accessibility.instance.colorSafe
        ? widget.hazard.kind.color
        : switch (widget.hazard.kind) {
            HazardKind.volcano => _volcanoColor(widget.hazard),
            HazardKind.earthquake => AppColors.primaryBlue,
            HazardKind.landslide => const Color(0xFFD97706),
            HazardKind.tsunami => const Color(0xFF0284C7),
          };
    final fg = widget.selected ? Colors.white : color;

    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final animating = _pulse.isAnimating;
        final progress = animating ? _pulse.value : 0.35;
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            if (animating)
              CustomPaint(
                size: const Size.square(68),
                painter: _PulseRingPainter(
                  progress: _pulse.value,
                  color: color,
                ),
              ),
            AnimatedScale(
              scale: widget.selected ? 1.18 : 1.0,
              duration: Motion.d(const Duration(milliseconds: 240)),
              curve: Curves.easeOutCubic,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: widget.selected ? color : AppColors.surfaceWhite,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: widget.selected ? Colors.white : color,
                    width: 2.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: widget.selected ? 0.16 : 0),
                      spreadRadius: widget.selected ? 5 : 0,
                    ),
                    const BoxShadow(
                      color: AppColors.shadow,
                      blurRadius: 8,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: Center(
                  child: CustomPaint(
                    size: const Size.square(24),
                    painter: _HazardIconPainter(
                      kind: widget.hazard.kind,
                      color: fg,
                      selected: widget.selected,
                      progress: progress,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HazardIconPainter extends CustomPainter {
  const _HazardIconPainter({
    required this.kind,
    required this.color,
    required this.selected,
    required this.progress,
  });

  final HazardKind kind;
  final Color color;
  final bool selected;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    switch (kind) {
      case HazardKind.volcano:
        _paintVolcano(canvas, size);
      case HazardKind.earthquake:
        _paintEarthquake(canvas, size);
      case HazardKind.landslide:
        _paintLandslide(canvas, size);
      case HazardKind.tsunami:
        _paintTsunami(canvas, size);
    }
  }

  void _paintVolcano(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Volcano cone with crater
    final cone = Path()
      ..moveTo(w * 0.10, h * 0.88)
      ..lineTo(w * 0.38, h * 0.40)
      ..lineTo(w * 0.62, h * 0.40)
      ..lineTo(w * 0.90, h * 0.88)
      ..close();
    canvas.drawPath(cone, Paint()..color = color);

    // Lava glow / sparks erupting upward from crater
    final lavaColor = selected ? AppColors.iconAmber : const Color(0xFFFF6B00);
    final t1 = progress;
    final t2 = (progress + 0.5) % 1.0;

    for (final (t, dx) in [(t1, -0.10), (t2, 0.11), (t1, 0.0)]) {
      final eased = Curves.easeOut.transform(t);
      final alpha = (1.0 - eased).clamp(0.0, 1.0);
      final x = w * (0.50 + dx * (0.5 + eased * 1.4));
      final y = h * (0.37 - eased * 0.28);
      final r = (1.9 - eased * 0.7).clamp(0.8, 2.2);
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()..color = lavaColor.withValues(alpha: alpha),
      );
    }

    // Flowing lava streak down the upper cone
    final flowPulse = 0.55 + 0.45 * math.sin(progress * math.pi * 2);
    final lavaFlow = Path()
      ..moveTo(w * 0.44, h * 0.40)
      ..quadraticBezierTo(w * 0.48, h * 0.55, w * 0.41, h * 0.68);
    canvas.drawPath(
      lavaFlow,
      Paint()
        ..color = lavaColor.withValues(alpha: flowPulse)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
  }

  void _paintEarthquake(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final shake = math.sin(progress * math.pi * 6) * (w * 0.04);

    // Shaking seismic waveform
    final wave = Path()
      ..moveTo(w * 0.08 + shake, h * 0.52)
      ..lineTo(w * 0.26 + shake, h * 0.52)
      ..lineTo(w * 0.36 + shake, h * 0.24)
      ..lineTo(w * 0.48 + shake, h * 0.78)
      ..lineTo(w * 0.60 + shake, h * 0.30)
      ..lineTo(w * 0.70 + shake, h * 0.62)
      ..lineTo(w * 0.78 + shake, h * 0.52)
      ..lineTo(w * 0.92 + shake, h * 0.52);
    canvas.drawPath(
      wave,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Expanding epicenter arc above & below
    final arcAlpha = (1.0 - progress) * 0.75;
    final arcSpread = w * (0.12 + progress * 0.12);
    final arcPaint = Paint()
      ..color = color.withValues(alpha: arcAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(w * 0.5, h * 0.5),
        width: arcSpread * 2,
        height: arcSpread * 2,
      ),
      -math.pi * 0.75,
      math.pi * 0.5,
      false,
      arcPaint,
    );
  }

  void _paintLandslide(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Steep slope
    final slope = Path()
      ..moveTo(w * 0.12, h * 0.84)
      ..lineTo(w * 0.12, h * 0.28)
      ..lineTo(w * 0.32, h * 0.28)
      ..lineTo(w * 0.84, h * 0.84)
      ..close();
    canvas.drawPath(slope, Paint()..color = color);

    // Sliding boulders moving down the slope
    final rockColor = selected ? AppColors.iconAmber : const Color(0xFFB45309);
    for (final (offset, r) in const [(0.0, 2.3), (0.45, 1.8), (0.75, 1.5)]) {
      final t = (progress + offset) % 1.0;
      final x = w * (0.38 + t * 0.44);
      final y = h * (0.26 + t * 0.50);
      final alpha = (1.0 - (t - 0.7).clamp(0.0, 0.3) / 0.3);
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()..color = rockColor.withValues(alpha: alpha),
      );
    }
  }

  void _paintTsunami(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final surge = math.sin(progress * math.pi * 2) * (w * 0.06);

    // Surging curled tsunami wave
    final wave = Path()
      ..moveTo(w * 0.10, h * 0.76)
      ..quadraticBezierTo(w * 0.24, h * 0.22, w * (0.58 + surge), h * 0.24)
      ..quadraticBezierTo(
        w * (0.82 + surge),
        h * 0.26,
        w * (0.72 + surge),
        h * 0.44,
      )
      ..quadraticBezierTo(
        w * (0.56 + surge),
        h * 0.38,
        w * (0.52 + surge),
        h * 0.52,
      )
      ..quadraticBezierTo(w * 0.62, h * 0.70, w * 0.90, h * 0.70)
      ..lineTo(w * 0.90, h * 0.84)
      ..lineTo(w * 0.10, h * 0.84)
      ..close();
    canvas.drawPath(wave, Paint()..color = color);

    // Foam droplets ahead of the crest
    final foamAlpha = 0.5 + 0.5 * math.cos(progress * math.pi * 2);
    canvas.drawCircle(
      Offset(w * (0.78 + surge * 0.6), h * 0.52),
      1.6,
      Paint()..color = color.withValues(alpha: foamAlpha),
    );
  }

  @override
  bool shouldRepaint(_HazardIconPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.color != color ||
      oldDelegate.selected != selected ||
      oldDelegate.progress != progress;
}

class _PulseRingPainter extends CustomPainter {
  const _PulseRingPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.width / 2;
    const minRadius = 18.0;

    for (final offset in const [0.0, 0.5]) {
      final t = (progress + offset) % 1.0;
      final eased = Curves.easeOut.transform(t);
      final radius = minRadius + (maxRadius - minRadius) * eased;
      final opacity = (1.0 - eased) * 0.45;
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = color.withValues(alpha: opacity),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color.withValues(alpha: opacity * 1.2),
      );
    }
  }

  @override
  bool shouldRepaint(_PulseRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
