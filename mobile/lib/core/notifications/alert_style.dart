import 'dart:typed_data';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../models/models.dart';
import '../storage/local_store.dart';

const bypassSirenKey = 'settings.bypass_dnd';
const sosVibrationKey = 'settings.flash_vibrate';
const alarmRingtoneUri = 'content://settings/system/alarm_alert';
const insistentFlag = 4;

final Int64List sosVibrationPattern = Int64List.fromList([
  0, 150, 150, 150, 150, 150, 450, //
  450, 150, 450, 150, 450, 450, //
  150, 150, 150, 150, 150, 1000,
]);

bool isSevereAlert(Alert alert) =>
    alert.tsunami ||
    (alert.kind == 'volcano_level' && alert.to >= 4) ||
    (alert.kind == 'earthquake' && (alert.magnitude ?? 0) >= 5.5);

class AlarmPrefs {
  const AlarmPrefs({this.bypass = true, this.sosVibration = true});

  factory AlarmPrefs.fromStore(LocalStore store) => AlarmPrefs(
    bypass: store.getBool(bypassSirenKey, true),
    sosVibration: store.getBool(sosVibrationKey, true),
  );

  final bool bypass;
  final bool sosVibration;
}

enum AlertStyle {
  standard('siaga_alerts', 'Peringatan bencana'),
  sos('siaga_alerts_sos', 'Peringatan bahaya (getar SOS)'),
  siren('siaga_siren', 'Sirine bencana'),
  sirenSos('siaga_siren_sos', 'Sirine bencana (getar SOS)');

  const AlertStyle(this.channelId, this.channelName);

  final String channelId;
  final String channelName;

  bool get isSiren => this == siren || this == sirenSos;
  bool get vibratesSos => this == sos || this == sirenSos;

  static AlertStyle forAlert({
    required bool severe,
    required AlarmPrefs prefs,
  }) {
    if (!severe) return standard;
    if (prefs.bypass) return prefs.sosVibration ? sirenSos : siren;
    return prefs.sosVibration ? sos : standard;
  }

  AndroidNotificationDetails androidDetails({Duration? timeout}) =>
      AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: 'Peringatan resmi gunung api dan gempa bumi',
        importance: Importance.max,
        priority: Priority.high,
        category: AndroidNotificationCategory.alarm,
        audioAttributesUsage: isSiren
            ? AudioAttributesUsage.alarm
            : AudioAttributesUsage.notification,
        sound: isSiren
            ? const UriAndroidNotificationSound(alarmRingtoneUri)
            : null,
        vibrationPattern: vibratesSos ? sosVibrationPattern : null,
        additionalFlags: this == standard
            ? null
            : Int32List.fromList(const [insistentFlag]),
        timeoutAfter: timeout?.inMilliseconds,
      );
}
