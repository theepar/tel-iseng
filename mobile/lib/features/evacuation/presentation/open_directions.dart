import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/network/api_client.dart';
import '../../../core/platform/maps_launcher.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/utils/format.dart';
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
          final start = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              scrollable: true,
              title: const Text(AppStrings.tripDirectPreview),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(option.destination.name),
                  if (option.distanceM > 0)
                    Text(formatKm(option.distanceM / 1000)),
                  if (warnings.isNotEmpty) Text(warnings.first),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text(AppStrings.cancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text(AppStrings.evacuationStartButton),
                ),
              ],
            ),
          );
          if (!context.mounted || start != true) return true;
          unawaited(
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                settings: const RouteSettings(
                  name: EvacuationNavigationScreen.routeName,
                ),
                builder: (_) => EvacuationNavigationScreen(
                  route: NavRoute.fromOption(option, target: point),
                  trackOnOpen: true,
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
