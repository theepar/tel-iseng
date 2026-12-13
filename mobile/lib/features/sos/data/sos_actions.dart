import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/platform/sos_launcher.dart';
import '../../../core/utils/format.dart';
import '../../hazard/models/hazard_summary.dart';
import 'sos_contacts.dart';
import 'sos_message.dart';

const _hazardReachKm = 100.0;
const _shelterReachKm = 30.0;

class SosActions {
  const SosActions();

  SosContacts contacts() => SosContacts(AppData.instance.store);

  Future<void> report() => AppData.instance.reportSos();

  Future<bool> sms(List<String> numbers, String body) =>
      composeSms(numbers, body);

  Future<bool> share(String text) => shareText(text);

  Future<bool> whatsApp(String phone, String text) => openWhatsApp(phone, text);

  Future<SosSituation> situation() async {
    final point = await _position();
    if (point == null) return const SosSituation();
    final data = AppData.instance;
    double km(LatLng to) =>
        const Distance().as(LengthUnit.Meter, point, to) / 1000;

    final near = [
      for (final h in data.hazards)
        if (h.isCurrent &&
            km(h.center) <= _hazardReachKm &&
            !(h.kind == HazardKind.volcano && h.scaleValue == 'Level I'))
          h,
    ]..sort((a, b) => km(a.center).compareTo(km(b.center)));
    final shelters = [
      for (final s in data.shelters)
        if (km(s.point) <= _shelterReachKm) s,
    ]..sort((a, b) => km(a.point).compareTo(km(b.point)));

    return SosSituation(
      point: point,
      placeName: await lookUpPlaceName(point.latitude, point.longitude),
      hazards: [
        for (final h in near.take(3))
          '${h.name} ${h.scaleValue} (${formatKm(km(h.center))})',
      ],
      nearby: shelters.isEmpty
          ? ''
          : '${shelters.first.name} (${formatKm(km(shelters.first.point))})',
    );
  }

  Future<LatLng?> _position() async {
    final data = AppData.instance;
    if (!data.useGps) return null;
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
      return LatLng(p.latitude, p.longitude);
    } catch (e) {
      debugPrint('sos position failed: $e');
      return data.gpsPosition;
    }
  }
}
