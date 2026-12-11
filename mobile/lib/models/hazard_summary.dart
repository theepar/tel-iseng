import 'package:latlong2/latlong.dart';

import '../l10n/app_strings.dart';

enum HazardKind { volcano, earthquake, landslide }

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
    this.safeRadiusKm = 7.0,
    this.shelterPoint,
    this.officialRoute = const [],
    this.evacTime,
    this.evacDistance,
    this.evacCapacity,
    this.shelterAddress,
    this.routeNote,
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
  final bool requiresEvacuation;
  final double safeRadiusKm;
  final LatLng? shelterPoint;
  final List<LatLng> officialRoute;
  final String? evacTime;
  final String? evacDistance;
  final String? evacCapacity;
  final String? shelterAddress;
  final String? routeNote;

  static const HazardSummary merapiSample = HazardSummary(
    name: AppStrings.merapiName,
    regionLabel: AppStrings.merapiLocation,
    coordsAndUpdated: AppStrings.merapiCoordsUpdated,
    advisoryText: AppStrings.merapiNotice,
    center: LatLng(-7.5407, 110.4457),
    timeValue: AppStrings.sampleTimeValue,
    scaleValue: AppStrings.sampleScaleValue,
    distanceValue: AppStrings.sampleDistanceValue,
    kind: HazardKind.volcano,
    occurredMinutesAgo: 3,
    requiresEvacuation: true,
    safeRadiusKm: 7.0,
    shelterPoint: LatLng(-7.6267, 110.4567),
    officialRoute: [
      LatLng(-7.5880, 110.4480),
      LatLng(-7.6040, 110.4515),
      LatLng(-7.6165, 110.4545),
      LatLng(-7.6267, 110.4567),
    ],
    evacTime: AppStrings.evacuationMetricTimeValue,
    evacDistance: AppStrings.evacuationMetricDistanceValue,
    evacCapacity: AppStrings.evacuationMetricCapacityValue,
    shelterAddress: AppStrings.evacuationShelterAddress,
    routeNote: AppStrings.evacuationRouteNote,
  );

  static const List<HazardSummary> sampleHazards = [
    merapiSample,
    HazardSummary(
      name: 'Gempa Bantul M 5.2',
      regionLabel: 'Barat Daya Bantul, DIY',
      coordsAndUpdated: '7.9500° LS, 110.3200° BT · Hari ini 11:20 WIB',
      advisoryText:
          'Gempa tektonik dangkal kedalaman 14 km, dirasakan III–IV MMI di Bantul & Yogyakarta. Tidak berpotensi tsunami.',
      center: LatLng(-7.9500, 110.3200),
      timeValue: '11:20 WIB',
      scaleValue: 'M 5.2',
      distanceValue: '18.4 km',
      kind: HazardKind.earthquake,
      occurredMinutesAgo: 180,
      requiresEvacuation: false,
      safeRadiusKm: 0,
    ),
    HazardSummary(
      name: 'Gerakan Tanah Menoreh',
      regionLabel: 'Samigaluh, Kulon Progo, DIY',
      coordsAndUpdated: '7.6650° LS, 110.1450° BT · Hari ini 08:10 WIB',
      advisoryText:
          'Curah hujan tinggi memicu retakan tanah sepanjang 25 m di tebing jalur penghubung desa.',
      center: LatLng(-7.6650, 110.1450),
      timeValue: '08:10 WIB',
      scaleValue: 'Tinggi',
      distanceValue: '12.1 km',
      kind: HazardKind.landslide,
      occurredMinutesAgo: 360,
      requiresEvacuation: true,
      safeRadiusKm: 2.0,
      shelterPoint: LatLng(-7.6820, 110.1620),
      officialRoute: [
        LatLng(-7.6680, 110.1480),
        LatLng(-7.6750, 110.1550),
        LatLng(-7.6820, 110.1620),
      ],
      evacTime: '12 mnt',
      evacDistance: '3.8 km',
      evacCapacity: '120 slot',
      shelterAddress: 'Balai Desa Samigaluh — Jalur Utama Menoreh, Kulon Progo',
      routeNote: 'Jalur alternatif menghindari tebing rawan longsor.',
    ),
  ];

  static HazardSummary get latestHazard {
    final sorted = [...sampleHazards]
      ..sort((a, b) => a.occurredMinutesAgo.compareTo(b.occurredMinutesAgo));
    return sorted.first;
  }
}
