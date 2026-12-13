import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/location/last_fix.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/notifications/alert_notifier.dart';
import 'package:tel_iseng/core/notifications/notification_service.dart';
import 'package:tel_iseng/core/notifications/push_service.dart';
import 'package:tel_iseng/core/storage/local_store.dart';

class FakeTransport implements PushTransport {
  FakeTransport({this.ready = true, this.subscribeWait});

  final bool ready;
  final Future<void>? subscribeWait;
  final List<String> subscribed = [];
  final List<String> unsubscribed = [];
  final StreamController<Map<String, String>> controller =
      StreamController<Map<String, String>>.broadcast();
  int inits = 0;

  @override
  Future<bool> init() async {
    inits++;
    return ready;
  }

  @override
  Future<void> subscribe(String topic) async {
    subscribed.add(topic);
    await subscribeWait;
  }

  @override
  Future<void> unsubscribe(String topic) async => unsubscribed.add(topic);

  @override
  Stream<Map<String, String>> get messages => controller.stream;
}

class RecordingNotifications extends NotificationService {
  final List<({int id, String title, String body})> shown = [];
  final List<({int id, String title, String body})> alarms = [];
  final List<int> order = [];

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {
    shown.add((id: id, title: title, body: body));
    order.add(id);
  }

  @override
  Future<void> alarm({
    required int id,
    required String title,
    required String body,
  }) async {
    alarms.add((id: id, title: title, body: body));
    order.add(id);
  }
}

Alert alert(int seq, {required int exp}) => Alert.fromPayload(seq, {
  'id': 'a$seq',
  'kind': 'volcano',
  'ts': 1000,
  'exp': exp,
  'code': 'MER',
  'name': 'Merapi',
  'from': 1,
  'to': 3,
});

void main() {
  Future<void> pump() => Future<void>.delayed(Duration.zero);

  group('PushService', () {
    test('subscribes to the region topic and wakes on alert data', () async {
      final transport = FakeTransport();
      final service = PushService(transport: transport);
      var wakes = 0;
      final ok = await service.start(
        regionSlug: 'magelang-sleman',
        onWake: () async => wakes++,
      );
      expect(ok, isTrue);
      expect(service.available, isTrue);
      expect(service.topic, 'region-magelang-sleman');
      expect(transport.subscribed, ['region-magelang-sleman']);

      transport.controller.add({'type': 'alert'});
      transport.controller.add({'type': 'wake'});
      transport.controller.add({'type': 'promo'});
      transport.controller.add({});
      await pump();
      expect(wakes, 2);
      await service.dispose();
    });

    test('listens while topic subscription is still pending', () async {
      final pending = Completer<void>();
      final transport = FakeTransport(subscribeWait: pending.future);
      final service = PushService(transport: transport);
      var wakes = 0;
      final start = service.start(
        regionSlug: 'magelang-sleman',
        onWake: () async => wakes++,
      );
      await pump();
      expect(transport.subscribed, ['region-magelang-sleman']);
      transport.controller.add({'type': 'wake'});
      await pump();
      expect(wakes, 1);
      pending.complete();
      expect(await start, isTrue);
      await service.dispose();
      await transport.controller.close();
    });

    test('stays off when Firebase is not configured', () async {
      final transport = FakeTransport(ready: false);
      final service = PushService(transport: transport);
      final ok = await service.start(
        regionSlug: 'magelang-sleman',
        onWake: () async {},
      );
      expect(ok, isFalse);
      expect(service.available, isFalse);
      expect(transport.subscribed, isEmpty);
    });

    test('the disabled service never subscribes', () async {
      final service = PushService.disabled();
      expect(
        await service.start(regionSlug: 'x', onWake: () async {}),
        isFalse,
      );
    });

    test('a changed region replaces the stored topic', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      final transport = FakeTransport();
      final first = PushService(transport: transport, store: store);
      await first.start(regionSlug: 'old-region', onWake: () async {});
      await first.dispose();

      final second = PushService(transport: transport, store: store);
      await second.start(regionSlug: 'new-region', onWake: () async {});
      expect(transport.unsubscribed, ['region-old-region']);
      expect(transport.subscribed, ['region-old-region', 'region-new-region']);
      expect(store.getString(PushService.topicKey), 'region-new-region');
      await second.dispose();
    });

    test('starting twice does not subscribe twice', () async {
      final transport = FakeTransport();
      final service = PushService(transport: transport);
      await service.start(regionSlug: 'r', onWake: () async {});
      await service.start(regionSlug: 'r', onWake: () async {});
      expect(transport.inits, 1);
      expect(transport.subscribed, hasLength(1));
      await service.dispose();
    });
  });

  group('notifyNewAlerts', () {
    final now = DateTime.fromMillisecondsSinceEpoch(2_000_000);

    test('skips expired alerts and caps at three', () async {
      final n = RecordingNotifications();
      final live = (now.millisecondsSinceEpoch ~/ 1000) + 600;
      await notifyNewAlerts(n, [
        alert(1, exp: 1),
        alert(2, exp: live),
        alert(3, exp: live),
        alert(4, exp: live),
        alert(5, exp: live),
      ], now: now);
      expect(n.shown.map((s) => s.id), [2, 3, 4]);
    });

    test('uses the alert sequence as a stable notification id', () async {
      final n = RecordingNotifications();
      final live = (now.millisecondsSinceEpoch ~/ 1000) + 600;
      await notifyNewAlerts(n, [alert(7, exp: live)], now: now);
      await notifyNewAlerts(n, [alert(7, exp: live)], now: now);
      expect(n.shown.map((s) => s.id), [7, 7]);
    });
  });
  group('siren', () {
    final now = DateTime.fromMillisecondsSinceEpoch(2_000_000);
    final live = (now.millisecondsSinceEpoch ~/ 1000) + 600;
    const crater = LatLng(-7.54, 110.446);
    const near = LatLng(-7.57, 110.446);
    const far = LatLng(-7.80, 110.365);

    Alert volcano(int seq, {int to = 4, double? radius = 7}) =>
        Alert.fromPayload(seq, {
          'id': 'v$seq',
          'kind': 'volcano_level',
          'exp': live,
          'name': 'Merapi',
          'from': to - 1,
          'to': to,
          'radius_km': radius,
          'lat': crater.latitude,
          'lng': crater.longitude,
        });

    Future<RecordingNotifications> notify(
      List<Alert> alerts,
      LatLng? fix,
    ) async {
      final n = RecordingNotifications();
      await notifyNewAlerts(n, alerts, now: now, locate: () async => fix);
      return n;
    }

    test('rings inside the danger radius of an Awas volcano', () async {
      final n = await notify([volcano(1)], near);
      expect(n.alarms.single.id, 1);
      expect(n.alarms.single.body, contains('di dalam radius bahaya'));
      expect(n.shown, isEmpty);
    });

    test(
      'stays ordinary outside the area, below Awas or without data',
      () async {
        for (final n in [
          await notify([volcano(1)], far),
          await notify([volcano(1)], null),
          await notify([volcano(1, to: 3)], near),
          await notify([volcano(1, radius: null)], near),
        ]) {
          expect(n.alarms, isEmpty);
          expect(n.shown.single.id, 1);
        }
      },
    );

    test('a large earthquake without an affected area does not ring', () async {
      final quake = Alert.fromPayload(3, {
        'id': 'q3',
        'kind': 'earthquake',
        'exp': live,
        'mag': 7.2,
        'tsunami': true,
        'lat': crater.latitude,
        'lng': crater.longitude,
      });
      final n = await notify([quake], crater);
      expect(n.alarms, isEmpty);
      expect(n.shown.single.id, 3);
    });

    test('keeps the siren when capped and posts it last', () async {
      final n = await notify([
        volcano(1),
        volcano(2, to: 2),
        volcano(3, to: 2),
        volcano(4, to: 2),
      ], near);
      expect(n.order, [2, 3, 1]);
    });

    test(
      'uses the last location the app saved, while GPS is allowed',
      () async {
        SharedPreferences.setMockInitialValues({});
        final store = await LocalStore.open();
        expect(await storedFix(), isNull);
        await saveLastFix(store, near);
        expect(await storedFix(), near);

        final n = RecordingNotifications();
        await notifyNewAlerts(n, [volcano(1)], now: now);
        expect(n.alarms.single.id, 1);

        await store.setBool('settings.precise_location', false);
        expect(await storedFix(), isNull);
      },
    );
  });
}
