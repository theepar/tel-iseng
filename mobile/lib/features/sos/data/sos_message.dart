import 'package:latlong2/latlong.dart';

import '../../../core/utils/format.dart';

const sosMessageLimit = 420;

class SosSituation {
  const SosSituation({
    this.point,
    this.placeName = '',
    this.hazards = const [],
    this.nearby = '',
  });

  final LatLng? point;
  final String placeName;
  final List<String> hazards;
  final String nearby;
}

String buildSosMessage(
  SosSituation at, {
  required DateTime now,
  String name = '',
}) {
  final point = at.point;
  final coords = point == null
      ? ''
      : '${point.latitude.toStringAsFixed(5)},${point.longitude.toStringAsFixed(5)}';
  String compose({
    required int hazards,
    required bool nearby,
    required bool closing,
  }) => [
    'SOS! Saya butuh bantuan darurat.',
    if (name.isNotEmpty) 'Dari: $name',
    'Waktu: ${formatDayClock(now, DateTime.utc(1970))}',
    if (at.placeName.isNotEmpty) 'Lokasi: ${at.placeName}',
    if (point == null) 'Lokasi tidak tersedia.',
    if (point != null) 'Koordinat: $coords',
    if (point != null) 'https://maps.google.com/?q=$coords',
    if (hazards > 0 && at.hazards.isNotEmpty)
      'Bahaya sekitar: ${at.hazards.take(hazards).join('; ')}',
    if (nearby && at.nearby.isNotEmpty) 'Posko terdekat: ${at.nearby}',
    if (closing) 'Dikirim lewat SIAGA.',
  ].join('\n').replaceAll(RegExp(r'[^\x20-\x7E\n]'), '');

  const trims = [
    (hazards: 3, nearby: true, closing: true),
    (hazards: 3, nearby: true, closing: false),
    (hazards: 3, nearby: false, closing: false),
    (hazards: 1, nearby: false, closing: false),
  ];
  var text = '';
  for (final t in trims) {
    text = compose(hazards: t.hazards, nearby: t.nearby, closing: t.closing);
    if (text.length <= sosMessageLimit) break;
  }
  return text;
}
