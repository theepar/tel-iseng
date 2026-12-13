import 'package:latlong2/latlong.dart';

import '../location/last_fix.dart';
import '../models/models.dart';
import '../utils/format.dart';
import 'notification_service.dart';

bool _severe(Alert a) => switch (a.kind) {
  'volcano_level' => a.to >= 4,
  'earthquake' => a.tsunami || (a.magnitude ?? 0) >= 5.5,
  _ => false,
};

bool _hasArea(Alert a) => a.point != null && (a.radiusKm ?? 0) > 0;

bool sirenApplies(Alert a, LatLng? fix) =>
    fix != null &&
    _severe(a) &&
    _hasArea(a) &&
    const Distance().as(LengthUnit.Meter, a.point!, fix) <= a.radiusKm! * 1000;

Future<void> notifyNewAlerts(
  NotificationService notifications,
  Iterable<Alert> alerts, {
  DateTime? now,
  Future<LatLng?> Function() locate = storedFix,
}) async {
  final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final live = alerts.where((a) => a.exp * 1000 > nowMs).toList();
  final fix = live.any((a) => _severe(a) && _hasArea(a))
      ? await locate()
      : null;
  final sirens = live.where((a) => sirenApplies(a, fix)).take(3).toList();
  final others = live.where((a) => !sirens.contains(a)).take(3 - sirens.length);
  for (final alert in others) {
    await notifications.show(
      id: alert.seq & 0x7fffffff,
      title: alertTitle(alert),
      body: alertBody(alert),
    );
  }
  for (final alert in sirens) {
    await notifications.alarm(
      id: alert.seq & 0x7fffffff,
      title: alertTitle(alert),
      body:
          'Lokasi terakhir Anda ada di dalam radius bahaya. ${alertBody(alert)}',
    );
  }
}
