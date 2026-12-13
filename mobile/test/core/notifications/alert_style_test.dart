import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/notifications/alert_style.dart';
import 'package:tel_iseng/core/storage/local_store.dart';

Alert _alert(String kind, {int to = 0, double? mag, bool tsunami = false}) =>
    Alert.fromPayload(1, {
      'id': 'a',
      'kind': kind,
      'to': to,
      'mag': mag,
      'tsunami': tsunami,
    });

void main() {
  test('only the most dangerous alerts are severe', () {
    expect(isSevereAlert(_alert('volcano_level', to: 3)), isFalse);
    expect(isSevereAlert(_alert('volcano_level', to: 4)), isTrue);
    expect(isSevereAlert(_alert('earthquake', mag: 5.4)), isFalse);
    expect(isSevereAlert(_alert('earthquake', mag: 5.5)), isTrue);
    expect(isSevereAlert(_alert('earthquake')), isFalse);
    expect(isSevereAlert(_alert('earthquake', tsunami: true)), isTrue);
    expect(isSevereAlert(_alert('eruption')), isFalse);
  });

  test('toggles pick the channel for a severe alert', () {
    AlertStyle pick(bool bypass, bool sos, {bool severe = true}) =>
        AlertStyle.forAlert(
          severe: severe,
          prefs: AlarmPrefs(bypass: bypass, sosVibration: sos),
        );

    expect(pick(true, true), AlertStyle.sirenSos);
    expect(pick(true, false), AlertStyle.siren);
    expect(pick(false, true), AlertStyle.sos);
    expect(pick(false, false), AlertStyle.standard);
    expect(pick(true, true, severe: false), AlertStyle.standard);
    expect(
      AlertStyle.values.map((s) => s.channelId).toSet(),
      hasLength(AlertStyle.values.length),
    );
  });

  test('the siren uses the alarm stream and repeats', () {
    final siren = AlertStyle.sirenSos.androidDetails();
    expect(siren.audioAttributesUsage, AudioAttributesUsage.alarm);
    expect(siren.sound?.sound, alarmRingtoneUri);
    expect(siren.vibrationPattern, sosVibrationPattern);
    expect(siren.additionalFlags, [insistentFlag]);
    expect(siren.timeoutAfter, isNull);

    final plain = AlertStyle.standard.androidDetails();
    expect(plain.channelId, 'siaga_alerts');
    expect(plain.sound, isNull);
    expect(plain.additionalFlags, isNull);

    final trial = AlertStyle.siren.androidDetails(
      timeout: const Duration(seconds: 15),
    );
    expect(trial.timeoutAfter, 15000);
    expect(trial.vibrationPattern, isNull);
  });

  test('the SOS pattern is three short, three long, three short', () {
    final pulses = [
      for (var i = 1; i < sosVibrationPattern.length; i += 2)
        sosVibrationPattern[i],
    ];
    expect(pulses, [150, 150, 150, 450, 450, 450, 150, 150, 150]);
    expect(sosVibrationPattern.first, 0);
  });

  test('toggles default to on and follow the store', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    expect(AlarmPrefs.fromStore(store).bypass, isTrue);
    expect(AlarmPrefs.fromStore(store).sosVibration, isTrue);

    await store.setBool(bypassSirenKey, false);
    expect(AlarmPrefs.fromStore(store).bypass, isFalse);
    expect(AlarmPrefs.fromStore(store).sosVibration, isTrue);
  });
}
