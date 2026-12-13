import 'package:latlong2/latlong.dart';

import '../../../core/models/models.dart';

enum HazardKind { volcano, earthquake, landslide, tsunami }

const currentHazardWindow = Duration(hours: 24);

class HazardSummary {
  const HazardSummary({
    required this.name,
    required this.regionLabel,
    required this.coordsAndUpdated,
    required this.advisoryText,
    required this.center,
    required this.timeValue,
    required this.scaleValue,
    required this.distanceValue,
    this.kind = HazardKind.volcano,
    this.occurredMinutesAgo = 0,
    this.requiresEvacuation = false,
    this.safeRadiusKm = 0,
    this.shelterPoint,
    this.officialRoute = const [],
    this.evacTime,
    this.evacDistance,
    this.evacCapacity,
    this.shelterAddress,
    this.routeNote,
    this.routeOption,
    this.area = '',
    this.hasHazardData = true,
  });

  final String name;
  final String regionLabel;
  final String coordsAndUpdated;
  final String advisoryText;
  final LatLng center;
  final String timeValue;
  final String scaleValue;
  final String distanceValue;
  final HazardKind kind;
  final int occurredMinutesAgo;

  bool get isCurrent =>
      kind == HazardKind.volcano ||
      occurredMinutesAgo < currentHazardWindow.inMinutes;
  final bool requiresEvacuation;
  final double safeRadiusKm;
  final LatLng? shelterPoint;
  final List<LatLng> officialRoute;
  final String? evacTime;
  final String? evacDistance;
  final String? evacCapacity;
  final String? shelterAddress;
  final String? routeNote;
  final RouteOption? routeOption;
  final String area;
  final bool hasHazardData;
}
