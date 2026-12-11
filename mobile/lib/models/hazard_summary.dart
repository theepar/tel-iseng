import 'package:latlong2/latlong.dart';

import '../l10n/app_strings.dart';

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
  });

  final String name;
  final String regionLabel;
  final String coordsAndUpdated;
  final String advisoryText;
  final LatLng center;
  final String timeValue;
  final String scaleValue;
  final String distanceValue;

  /// Default sample matching the design and `magelang-sleman` region.
  static const HazardSummary merapiSample = HazardSummary(
    name: AppStrings.merapiName,
    regionLabel: AppStrings.merapiLocation,
    coordsAndUpdated: AppStrings.merapiCoordsUpdated,
    advisoryText: AppStrings.merapiNotice,
    center: LatLng(-7.5407, 110.4457),
    timeValue: AppStrings.sampleTimeValue,
    scaleValue: AppStrings.sampleScaleValue,
    distanceValue: AppStrings.sampleDistanceValue,
  );
}
