import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../network/api_client.dart';
import '../identity/device_identity.dart';
import '../storage/local_store.dart';
import '../sync/sync_service.dart';
import 'alert_notifier.dart';
import 'alert_style.dart';
import 'notification_service.dart';

bool isAlertWake(Map<String, dynamic> data) =>
    data['type'] == 'alert' || data['type'] == 'wake';

@pragma('vm:entry-point')
Future<void> pushBackgroundHandler(RemoteMessage message) async {
  if (!isAlertWake(message.data)) return;
  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('push background init failed: $e');
    return;
  }
  await runBackgroundSync();
}

Future<void> runBackgroundSync({
  SyncService? sync,
  NotificationService? notifications,
  AlarmPrefs? prefs,
}) async {
  try {
    final notifier = notifications ?? NotificationService();
    var service = sync;
    var alarm = prefs ?? const AlarmPrefs();
    if (service == null) {
      final store = await LocalStore.open();
      alarm = prefs ?? AlarmPrefs.fromStore(store);
      final api = ApiClient(identity: DeviceIdentity.ephemeral());
      service = SyncService(api, store);
    }
    final result = await service.sync();
    await notifyNewAlerts(notifier, result.newAlerts, prefs: alarm);
  } catch (e) {
    debugPrint('push background sync failed: $e');
  }
}
