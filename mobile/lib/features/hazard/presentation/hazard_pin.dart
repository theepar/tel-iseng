import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../../core/accessibility/accessibility.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/app_theme.dart';
import '../models/hazard_style.dart';
import '../models/hazard_summary.dart';

Color _volcanoColor(HazardSummary hazard) {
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

/// Returns the display color for a hazard pinpoint based on its kind and status.
Color hazardPinColor(HazardSummary hazard) => Accessibility.instance.colorSafe
    ? hazard.kind.color
    : switch (hazard.kind) {
        HazardKind.volcano => _volcanoColor(hazard),
        HazardKind.earthquake => AppColors.primaryBlue,
        HazardKind.landslide => const Color(0xFFD97706),
        HazardKind.tsunami => const Color(0xFF0284C7),
      };

/// Circular highlight rendered around the currently selected hazard pinpoint.
/// Uses the hazard's real danger radius in meters when available, otherwise a
/// fixed screen-pixel ring so the selection indicator stays visible at any zoom.
class HazardSelectionCircle extends StatelessWidget {
  const HazardSelectionCircle({super.key, required this.hazard});

  final HazardSummary hazard;

  @override
  Widget build(BuildContext context) {
    final color = hazard.requiresEvacuation
        ? AppColors.iconRed
        : hazardPinColor(hazard);
    final camera = MapCamera.of(context);
    final metersPerPixel =
        156543.03392 *
        math.cos(hazard.center.latitude * math.pi / 180) /
        math.pow(2, camera.zoom);
    final radiusPx = hazard.safeRadiusKm > 0
        ? (hazard.safeRadiusKm * 1000) / metersPerPixel
        : 0.0;
    if (radiusPx >= 36) {
      return CircleLayer(
        circles: [
          CircleMarker(
            point: hazard.center,
            radius: hazard.safeRadiusKm * 1000,
            useRadiusInMeter: true,
            color: color.withValues(alpha: 0.14),
            borderColor: color.withValues(alpha: 0.6),
            borderStrokeWidth: 2,
          ),
        ],
      );
    }
    return MarkerLayer(
      markers: [
        Marker(
          point: hazard.center,
          width: 84,
          height: 84,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.14),
                border: Border.all(
                  color: color.withValues(alpha: 0.6),
                  width: 2,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Map marker for a hazard whose size follows the map scale when a real radius is known with a disaster-specific icon
/// (erupting lava, seismic tremor, sliding debris, or surging tsunami wave).
class HazardPin extends StatefulWidget {
  HazardPin({
    super.key,
    required HazardSummary hazard,
    this.selected = false,
    this.size = 24,
    this.animate = true,
  }) : kind = hazard.kind,
       colorOverride = hazardPinColor(hazard),
       radiusMeters = hazard.safeRadiusKm * 1000,
       latitude = hazard.center.latitude;

  const HazardPin.raw({
    super.key,
    required this.kind,
    required Color color,
    this.selected = false,
    this.size = 24,
    this.animate = true,
  }) : colorOverride = color,
       radiusMeters = 0,
       latitude = 0;

  final HazardKind kind;
  final Color colorOverride;
  final double radiusMeters;
  final double latitude;
  final bool selected;
  final double size;
  final bool animate;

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
  void didUpdateWidget(covariant HazardPin oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _syncAnimation();
    }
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
        widget.animate &&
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

  @override
  Widget build(BuildContext context) {
    final zoom = MapCamera.maybeOf(context)?.zoom;
    final double effectiveSize;
    if (zoom == null) {
      effectiveSize = widget.size;
    } else if (widget.radiusMeters > 0) {
      final metersPerPixel =
          156543.03392 *
          math.cos(widget.latitude * math.pi / 180) /
          math.pow(2, zoom);
      final radiusPixels = widget.radiusMeters / metersPerPixel;
      effectiveSize = (radiusPixels * 0.3).clamp(18.0, 56.0);
    } else {
      final zoomFactor = (1.0 + ((zoom - 8.5) / 5.5) * 1.4).clamp(1.0, 2.4);
      effectiveSize = widget.size * zoomFactor;
    }

    return Center(
      child: SizedBox.square(
        dimension: effectiveSize,
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.square(effectiveSize),
            painter: _HazardIconPainter(
              kind: widget.kind,
              color: widget.colorOverride,
              pulse: _pulse,
              animate: widget.animate,
            ),
          ),
        ),
      ),
    );
  }
}

class _HazardIconPainter extends CustomPainter {
  _HazardIconPainter({
    required this.kind,
    required this.color,
    required this.pulse,
    required this.animate,
  }) : super(repaint: pulse);

  final HazardKind kind;
  final Color color;
  final AnimationController pulse;
  final bool animate;

  double get progress => pulse.isAnimating ? pulse.value : 0.35;

  static final Paint _haloStroke = Paint()
    ..color = Colors.white.withValues(alpha: 0.92)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.6
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;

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

    final cone = Path()
      ..moveTo(w * 0.10, h * 0.88)
      ..lineTo(w * 0.38, h * 0.40)
      ..lineTo(w * 0.62, h * 0.40)
      ..lineTo(w * 0.90, h * 0.88)
      ..close();
    canvas.drawPath(cone, _haloStroke);
    canvas.drawPath(cone, Paint()..color = color);

    if (!animate) return;

    const lavaColor = Color(0xFFFF6B00);
    final t1 = progress;
    final t2 = (progress + 0.5) % 1.0;

    for (final (t, dx) in [(t1, -0.10), (t2, 0.11), (t1, 0.0)]) {
      final eased = Curves.easeOut.transform(t);
      final alpha = (1.0 - eased).clamp(0.0, 1.0);
      final x = w * (0.50 + dx * (0.5 + eased * 1.4));
      final y = h * (0.37 - eased * 0.28);
      final r = (2.0 - eased * 0.7).clamp(0.8, 2.2);
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()..color = lavaColor.withValues(alpha: alpha),
      );
    }

    final flowPulse = 0.60 + 0.40 * math.sin(progress * math.pi * 2);
    final lavaFlow = Path()
      ..moveTo(w * 0.44, h * 0.40)
      ..quadraticBezierTo(w * 0.48, h * 0.55, w * 0.41, h * 0.68);
    canvas.drawPath(
      lavaFlow,
      Paint()
        ..color = Colors.white.withValues(alpha: flowPulse * 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round,
    );
  }

  void _paintEarthquake(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final shake = animate ? math.sin(progress * math.pi * 6) * (w * 0.04) : 0.0;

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
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      wave,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    if (!animate) return;
    final arcAlpha = (1.0 - progress) * 0.85;
    final arcSpread = w * (0.14 + progress * 0.14);
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(w * 0.5, h * 0.5),
        width: arcSpread * 2,
        height: arcSpread * 2,
      ),
      -math.pi * 0.75,
      math.pi * 0.5,
      false,
      Paint()
        ..color = color.withValues(alpha: arcAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
  }

  void _paintLandslide(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final slope = Path()
      ..moveTo(w * 0.12, h * 0.84)
      ..lineTo(w * 0.12, h * 0.28)
      ..lineTo(w * 0.32, h * 0.28)
      ..lineTo(w * 0.84, h * 0.84)
      ..close();
    canvas.drawPath(slope, _haloStroke);
    canvas.drawPath(slope, Paint()..color = color);

    const rockColor = Color(0xFFB45309);
    for (final (offset, r) in const [(0.0, 2.2), (0.45, 1.8), (0.75, 1.5)]) {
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
    final surge = animate ? math.sin(progress * math.pi * 2) * (w * 0.06) : 0.0;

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
    canvas.drawPath(wave, _haloStroke);
    canvas.drawPath(wave, Paint()..color = color);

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
      oldDelegate.pulse != pulse ||
      oldDelegate.animate != animate;
}
