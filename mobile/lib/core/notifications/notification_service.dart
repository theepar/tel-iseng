import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'simulation_schedule.dart';

class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _channelId = 'siaga_alerts';
  static const _channelName = 'Peringatan bencana';
  static const _channelDescription =
      'Peringatan resmi gunung api dan gempa bumi';

  static const _sirenChannelId = 'siaga_siren';
  static const _sirenChannelName = 'Sirine darurat';
  static const _sirenChannelDescription =
      'Sirine dan getar SOS saat Anda berada di dalam radius bahaya';
  static const _siren = RawResourceAndroidNotificationSound('siren');
  static const _insistent = 4;
  static final _sosPattern = Int64List.fromList([
    0,
    200,
    200,
    200,
    200,
    200,
    600,
    600,
    200,
    600,
    200,
    600,
    600,
    200,
    200,
    200,
    200,
    200,
    1400,
  ]);

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> init() async {
    if (!_supported || _ready) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings(
            '@drawable/ic_launcher_monochrome',
          ),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await android?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: _channelDescription,
          importance: Importance.max,
        ),
      );
      await android?.createNotificationChannel(
        AndroidNotificationChannel(
          _sirenChannelId,
          _sirenChannelName,
          description: _sirenChannelDescription,
          importance: Importance.max,
          sound: _siren,
          audioAttributesUsage: AudioAttributesUsage.alarm,
          vibrationPattern: _sosPattern,
        ),
      );
      _ready = true;
    } catch (e) {
      debugPrint('notifications init failed: $e');
    }
  }

  Future<bool> requestPermission() async {
    if (!_supported) return false;
    await init();
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.requestNotificationsPermission() ?? false;
      }
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      if (ios != null) {
        return await ios.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            false;
      }
    } catch (e) {
      debugPrint('notification permission failed: $e');
    }
    return false;
  }

  // Alert sequence IDs are nonnegative. A single request ID replaces the
  // previous recurrence without cancelling any real alerts.
  static const _simulationId = -7001;
  static const _simulationChannel = AndroidNotificationChannel(
    'siaga_simulation',
    'Simulasi evakuasi',
    description: 'Pengingat latihan evakuasi terjadwal',
    importance: Importance.high,
    audioAttributesUsage: AudioAttributesUsage.alarm,
  );

  Future<SimulationIssue?> applySimulation(
    SimulationSchedule schedule, {
    required bool requestAccess,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return schedule == SimulationSchedule.off
          ? null
          : SimulationIssue.unsupported;
    }
    await init();
    if (!_ready) return SimulationIssue.failed;
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()!;
      if (schedule == SimulationSchedule.off) {
        await android.cancel(id: _simulationId);
        return null;
      }
      if (await android.areNotificationsEnabled() != true &&
          (!requestAccess || !await requestPermission())) {
        return SimulationIssue.permission;
      }
      await android.createNotificationChannel(_simulationChannel);
      final channels = await android.getNotificationChannels();
      if (channels?.any(
            (channel) =>
                channel.id == _simulationChannel.id &&
                channel.importance == Importance.none,
          ) ==
          true) {
        return SimulationIssue.permission;
      }
      await android.zonedSchedule(
        id: _simulationId,
        title: 'Simulasi evakuasi SIAGA',
        body: 'Ini pengingat latihan, bukan peringatan bencana. Buka SIAGA untuk memeriksa checklist tas siaga.',
        scheduledDate: schedule.nextAfter(DateTime.now())!,
        matchDateTimeComponents: schedule == SimulationSchedule.weekly
            ? DateTimeComponents.dayOfWeekAndTime
            : DateTimeComponents.dayOfMonthAndTime,
        scheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: AndroidNotificationDetails(
          _simulationChannel.id,
          _simulationChannel.name,
          channelDescription: _simulationChannel.description,
          importance: _simulationChannel.importance,
          audioAttributesUsage: _simulationChannel.audioAttributesUsage,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
        ),
      );
      return null;
    } catch (e) {
      debugPrint('simulation scheduling failed: $e');
      return SimulationIssue.failed;
    }
  }

  Future<void> alarm({
    required int id,
    required String title,
    required String body,
  }) async {
    if (!_supported) return;
    await init();
    if (!_ready) return;
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _sirenChannelId,
            _sirenChannelName,
            channelDescription: _sirenChannelDescription,
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.alarm,
            sound: _siren,
            audioAttributesUsage: AudioAttributesUsage.alarm,
            vibrationPattern: _sosPattern,
            additionalFlags: Int32List.fromList([_insistent]),
            visibility: NotificationVisibility.public,
            styleInformation: BigTextStyleInformation(body),
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentSound: true,
          ),
        ),
      );
    } catch (e) {
      debugPrint('siren failed: $e');
    }
  }

  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {
    if (!_supported) return;
    await init();
    if (!_ready) return;
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            channelDescription: _channelDescription,
            importance: Importance.max,
            priority: Priority.high,
            category: AndroidNotificationCategory.alarm,
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentSound: true,
          ),
        ),
      );
    } catch (e) {
      debugPrint('notification show failed: $e');
    }
  }
}
