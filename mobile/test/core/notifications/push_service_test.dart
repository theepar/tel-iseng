import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/notifications/alert_style.dart';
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
  final List<AlertStyle> styles = [];

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    AlertStyle style = AlertStyle.standard,
    Duration? timeout,
  }) async {
    styles.add(style);
    shown.add((id: id, title: title, body: body));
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
}
