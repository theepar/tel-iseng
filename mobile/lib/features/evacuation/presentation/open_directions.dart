import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/motion/motion.dart';
import '../../../core/network/api_client.dart';
import '../../../core/platform/maps_launcher.dart';
import '../data/nav_session.dart';
import 'evacuation_navigation_screen.dart';

bool _opening = false;

Future<bool> openDirections(
  BuildContext context,
  LatLng point,
  String name,
) async {
  if (_opening) return true;
  _opening = true;
  try {
    final data = AppData.instance;
    final from = data.gpsPosition;
    if (from != null) {
      try {
        final advice = await data.routes
            .routeTo(from, point, name: name)
            .timeout(const Duration(seconds: 12));
        final option = advice.options.isEmpty ? null : advice.options.first;
        if (option != null && option.points.length >= 2) {
          if (!context.mounted) return true;
          final warnings = [...advice.warnings, ...option.warnings];
          if (warnings.isNotEmpty) {
            ScaffoldMessenger.of(
              context,
            ).showNotice(SnackBar(content: Text(warnings.first)));
          }
          unawaited(
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => EvacuationNavigationScreen(
                  route: NavRoute.fromOption(option, target: point),
                ),
              ),
            ),
          );
          return true;
        }
      } on ApiException catch (e) {
        debugPrint('directions unavailable: ${e.statusCode} ${e.code}');
      } on TimeoutException {
        debugPrint('directions timed out');
      }
    }
    return await openInGoogleMaps(point.latitude, point.longitude);
  } finally {
    _opening = false;
  }
}
