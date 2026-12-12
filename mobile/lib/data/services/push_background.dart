import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../identity/device_identity.dart';
import '../store/local_store.dart';
import '../sync/sync_service.dart';
import 'alert_notifier.dart';
import 'notification_service.dart';

@pragma('vm:entry-point')
Future<void> pushBackgroundHandler(RemoteMessage message) async {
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
}) async {
  try {
    final notifier = notifications ?? NotificationService();
    var service = sync;
    if (service == null) {
      final store = await LocalStore.open();
      final api = ApiClient(identity: DeviceIdentity.ephemeral());
      service = SyncService(api, store);
    }
    final result = await service.sync();
    await notifyNewAlerts(notifier, result.newAlerts);
  } catch (e) {
    debugPrint('push background sync failed: $e');
  }
}
