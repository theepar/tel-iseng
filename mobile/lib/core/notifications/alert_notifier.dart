import '../utils/format.dart';
import '../models/models.dart';
import 'alert_style.dart';
import 'notification_service.dart';

Future<void> notifyNewAlerts(
  NotificationService notifications,
  Iterable<Alert> alerts, {
  AlarmPrefs prefs = const AlarmPrefs(),
  DateTime? now,
}) async {
  final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final live = alerts.where((a) => a.exp * 1000 > nowMs);
  for (final alert in live.take(3)) {
    await notifications.show(
      id: alert.seq & 0x7fffffff,
      title: alertTitle(alert),
      body: alertBody(alert),
      style: AlertStyle.forAlert(severe: isSevereAlert(alert), prefs: prefs),
    );
  }
}
