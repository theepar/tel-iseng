import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';

import '../../core/strings/app_strings.dart';
import '../../core/theme/app_theme.dart';

enum _MapOrientation { northUp, followHeading }

class MapCompass extends StatefulWidget {
  const MapCompass({super.key, required this.mapController});

  final MapController mapController;

  static const interactions = InteractionOptions(
    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
  );

  @override
  State<MapCompass> createState() => _MapCompassState();
}

class _MapCompassState extends State<MapCompass> {
  static final _headings = const EventChannel('tel_iseng/map_heading')
      .receiveBroadcastStream();

  _MapOrientation _mode = _MapOrientation.northUp;
  StreamSubscription<dynamic>? _subscription;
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

  void _select(_MapOrientation mode) {
    if (mode == _mode) return;
    setState(() {
      _mode = mode;
      _unavailable = false;
      _heading = null;
    });
    widget.mapController.rotate(0);
    _updateSubscription();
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
    widget.mapController.rotate(-(heading ?? 0));
    setState(() => _heading = heading);
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final heading = _heading;
    final angle = -(heading ?? 0) * math.pi / 180;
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
      child: Material(
        color: AppColors.surfaceWhite,
        shape: const CircleBorder(),
        elevation: 3,
        shadowColor: AppColors.shadow,
        child: PopupMenuButton<_MapOrientation>(
          tooltip: label,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          onSelected: _select,
          itemBuilder: (_) => [
            CheckedPopupMenuItem(
              value: _MapOrientation.northUp,
              checked: !_follow,
              child: const Text(AppStrings.mapNorthUp),
            ),
            CheckedPopupMenuItem(
              value: _MapOrientation.followHeading,
              checked: _follow,
              enabled: _supported,
              child: Text(
                _supported
                    ? AppStrings.mapFollowHeading
                    : AppStrings.mapCompassUnavailable,
              ),
            ),
          ],
          child: ExcludeSemantics(
            child: SizedBox.square(
              dimension: 56,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  for (final (index, direction) in ['U', 'T', 'S', 'B'].indexed)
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
                  Transform.rotate(
                    angle: angle,
                    child: Icon(
                      Icons.navigation_rounded,
                      size: 17,
                      color: _follow && heading != null
                          ? AppColors.primaryBlue
                          : AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
