import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../core/strings/app_strings.dart';
import '../../core/motion/motion.dart';
import '../../core/theme/app_theme.dart';

enum _MapOrientation { northUp, followHeading }

class MapCompass extends StatefulWidget {
  const MapCompass({super.key, required this.mapController});

  final MapController mapController;

  static const interactions = InteractionOptions(
    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
  );

  static InteractionOptions interactionsFor(BuildContext context) {
    MotionScope.watch(context);
    if (Motion.instance.enabled) return interactions;
    return InteractionOptions(
      flags: interactions.flags & ~InteractiveFlag.flingAnimation,
      doubleTapZoomDuration: Duration.zero,
    );
  }

  @override
  State<MapCompass> createState() => _MapCompassState();
}

class _MapCompassState extends State<MapCompass>
    with SingleTickerProviderStateMixin {
  static final _headings = const EventChannel('tel_iseng/map_heading')
      .receiveBroadcastStream();

  _MapOrientation _mode = _MapOrientation.northUp;
  StreamSubscription<dynamic>? _subscription;
  late final _rotation = AnimationController.unbounded(vsync: this)
    ..addListener(_rotateMap);
  double? _heading;
  bool _unavailable = false;

  bool get _follow => _mode == _MapOrientation.followHeading;
  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateSubscription();
  }

  void _updateSubscription() {
    if (_follow && TickerMode.valuesOf(context).enabled) {
      _subscription ??= _headings.listen(
        (value) => _setHeading(value is num ? value.toDouble() : null),
        onError: (Object error) {
          if (!mounted || !_follow) return;
          setState(() => _unavailable = true);
          _setHeading(null);
        },
      );
    } else {
      unawaited(_subscription?.cancel());
      _subscription = null;
    }
  }

  void _toggle() {
    final mode = _follow
        ? _MapOrientation.northUp
        : _MapOrientation.followHeading;
    if (mode == _MapOrientation.followHeading && !_supported) return;
    setState(() {
      _mode = mode;
      _unavailable = false;
      _heading = null;
    });
    if (!_follow) _turnTo(0, switching: true);
    _updateSubscription();
  }

  void _rotateMap() {
    widget.mapController.rotate(_rotation.value % 360);
  }

  void _turnTo(double target, {required bool switching}) {
    // Continue from the visible angle, even across north or mid-turn.
    final current = _rotation.value;
    final delta = (target - current + 180) % 360 - 180;
    if (!Motion.instance.enabled || delta.abs() < 0.01) {
      _rotation.value = target;
      return;
    }
    _rotation.animateTo(
      current + delta,
      duration: Duration(milliseconds: switching ? 320 : 135),
      curve: switching ? Curves.easeInOutCubic : Curves.easeOutQuad,
    );
  }

  void _setHeading(double? value) {
    if (!mounted || !_follow) return;
    final heading = value != null && value.isFinite ? value % 360 : null;
    final previous = _heading;
    if (previous == heading) return;
    if (previous != null && heading != null) {
      final change = ((heading - previous + 180) % 360 - 180).abs();
      if (change < 2) return;
    }
    _turnTo(-(heading ?? 0), switching: previous == null || heading == null);
    setState(() {
      _heading = heading;
      if (heading != null) _unavailable = false;
    });
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final heading = _heading;
    final label = switch (_mode) {
      _MapOrientation.northUp => AppStrings.mapNorthUp,
      _MapOrientation.followHeading when _unavailable =>
        AppStrings.mapCompassUnavailable,
      _MapOrientation.followHeading when heading == null =>
        AppStrings.mapCompassWaiting,
      _MapOrientation.followHeading =>
        '${AppStrings.mapFollowHeading} · ${heading!.round() % 360}°',
    };
    return Semantics(
      label: label,
      button: true,
      toggled: _follow,
      onTap: _toggle,
      child: Material(
        color: AppColors.surfaceWhite,
        shape: const CircleBorder(),
        elevation: 3,
        shadowColor: AppColors.shadow,
        child: PressableInkWell(
          customBorder: const CircleBorder(),
          onTap: _toggle,
          child: ExcludeSemantics(
            child: TweenAnimationBuilder<double>(
              tween: Tween(
                end: !_follow || _unavailable
                    ? 0
                    : heading == null
                    ? 0.4
                    : 1,
              ),
              duration: Motion.d(const Duration(milliseconds: 220)),
              curve: Curves.easeOutCubic,
              child: AnimatedBuilder(
                animation: _rotation,
                builder: (context, _) {
                  final angle = _rotation.value * math.pi / 180;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      for (final (index, direction) in [
                        'U',
                        'T',
                        'S',
                        'B',
                      ].indexed)
                        Transform.translate(
                          offset: Offset.fromDirection(
                            angle + index * math.pi / 2 - math.pi / 2,
                            19,
                          ),
                          child: Text(
                            direction,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: index == 0
                                  ? AppColors.iconRed
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              builder: (context, active, dial) => Container(
                width: 56,
                height: 56,
                foregroundDecoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    width: 2,
                    color: AppColors.primaryBlue.withValues(alpha: active),
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    dial!,
                    Icon(
                      Icons.navigation_rounded,
                      size: 17 + active * 3,
                      color: Color.lerp(
                        AppColors.textPrimary,
                        _unavailable
                            ? AppColors.iconRed
                            : AppColors.primaryBlue,
                        _unavailable ? 1 : active,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
