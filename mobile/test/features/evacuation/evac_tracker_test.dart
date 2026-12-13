import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/evacuation/data/evac_tracker.dart';
import 'package:tel_iseng/features/evacuation/presentation/evac_trip_card.dart';

RouteOption option({
  String id = 'p1',
  String type = 'posko',
  String forumId = 'merapi:p1',
}) => RouteOption.fromJson({
  'rank': 1,
  'destination': {
    'id': id,
    'name': 'Posko Uji',
    'type': type,
    'lat': -7.6,
    'lng': 110.4,
    'forum_id': forumId,
  },
  'distance_m': 1200,
  'duration_s': 900,
  'avoids_hazards': true,
  'geometry': {
    'coordinates': [
      [110.45, -7.62],
      [110.4, -7.6],
    ],
  },
});

RouteAdvice adviceWith(List<RouteOption> options) => RouteAdvice(
  mode: 'pedestrian',
  origin: const LatLng(-7.62, 110.45),
  options: options,
  suggestPosko: null,
  warnings: const [],
  disclaimer: '',
  fetchedAt: DateTime(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const method = MethodChannel('id.teliseng/evac');
  const events = EventChannel('id.teliseng/evac_events');

  late List<MethodCall> calls;
  late MockStreamHandlerEventSink sink;
  late Map<String, Object?> replies;
  late EvacTracker tracker;

  setUp(() async {
    calls = [];
    replies = {'start': 'ok', 'state': null, 'consumeLaunch': null};
    messenger.setMockMethodCallHandler(method, (call) async {
      calls.add(call);
      return replies[call.method];
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (args, s) {
          sink = s;
        },
      ),
    );
    tracker = EvacTracker(method: method, events: events, supported: true);
    await tracker.init();
  });

  tearDown(() {
    tracker.dispose();
    messenger.setMockMethodCallHandler(method, null);
    messenger.setMockStreamHandler(events, null);
  });

  Future<void> pump() => Future<void>.delayed(Duration.zero);

  Map<String, Object?> stateEvent({
    String stage = 'en_route',
    double remaining = 800,
    bool running = true,
  }) => {
    'type': 'state',
    'running': running,
    'tripId': 't1',
    'destId': 'p1',
    'destName': 'Posko Uji',
    'kind': 'posko',
    'forumId': 'merapi:p1',
    'destLat': -7.6,
    'destLng': 110.4,
    'mode': 'pedestrian',
    'gpsOn': true,
    'hasFix': true,
    'remainingM': remaining,
    'totalM': 1200.0,
    'progress': 0.33,
    'etaS': 600.0,
    'stage': stage,
    'lat': -7.61,
    'lng': 110.42,
  };

  test('start sends the route and marks the trip active', () async {
    final result = await tracker.start(
      option: option(),
      from: const LatLng(-7.63, 110.46),
      mode: 'pedestrian',
    );
    expect(result, EvacStartResult.ok);
    expect(tracker.active, isTrue);
    final call = calls.firstWhere((c) => c.method == 'start');
    final args = call.arguments as Map;
    expect(args['destId'], 'p1');
    expect(args['kind'], 'posko');
    expect(args['forumId'], 'merapi:p1');
    expect(args['mode'], 'pedestrian');
    expect((args['lats'] as List).length, 3);
    expect((args['lats'] as List).first, -7.63);
    expect(args['durationS'], 900);
  });

  test('start maps native error codes', () async {
    replies['start'] = 'no_location_permission';
    expect(
      await tracker.start(
        option: option(),
        from: const LatLng(0, 0),
        mode: 'auto',
      ),
      EvacStartResult.noLocationPermission,
    );
    expect(tracker.trip, isNull);
    replies['start'] = 'notifications_disabled';
    expect(
      await tracker.start(
        option: option(),
        from: const LatLng(0, 0),
        mode: 'auto',
      ),
      EvacStartResult.notificationsDisabled,
    );
    replies['start'] = 'foreground_denied';
    expect(
      await tracker.start(
        option: option(),
        from: const LatLng(0, 0),
        mode: 'auto',
      ),
      EvacStartResult.failed,
    );
  });

  test(
    'an active native trip restores its saved route after reopening',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      tracker.attachStore(store);
      final expected = option();
      await tracker.start(
        option: expected,
        from: const LatLng(-7.63, 110.46),
        mode: 'pedestrian',
      );
      final tripId = tracker.trip!.tripId;
      tracker.dispose();

      replies['state'] = {...stateEvent(), 'tripId': tripId};
      tracker = EvacTracker(method: method, events: events, supported: true)
        ..attachStore(store);
      await tracker.init();
      expect(tracker.route?.points, expected.points);
      expect(tracker.active, isTrue);

      expect(await tracker.stop(), isTrue);
      expect(tracker.route, isNull);
      expect(store.getMap('evac.active_route'), isNull);
    },
  );

  test('unsupported platforms never touch the channel', () async {
    calls.clear();
    final other = EvacTracker(method: method, events: events, supported: false);
    expect(
      await other.start(
        option: option(),
        from: const LatLng(0, 0),
        mode: 'auto',
      ),
      EvacStartResult.unsupported,
    );
    expect(calls, isEmpty);
  });

  test('state events update progress and arrival sticks', () async {
    sink.success(stateEvent());
    await pump();
    expect(tracker.trip?.remainingM, 800);
    expect(tracker.trip?.stage, EvacStage.enRoute);
    expect(tracker.trip?.destName, 'Posko Uji');

    sink.success({'type': 'arrived', 'tripId': 't1', 'destId': 'p1'});
    await pump();
    expect(tracker.trip?.arrived, isTrue);
    expect(tracker.trip?.progress, 1);
    expect(tracker.active, isFalse);

    sink.success(stateEvent(stage: 'arrived', remaining: 0, running: false));
    await pump();
    expect(tracker.trip?.arrived, isTrue);

    tracker.dismissArrived();
    expect(tracker.trip, isNull);
  });

  test('stopped and error events clear the trip', () async {
    sink.success(stateEvent());
    await pump();
    sink.success({'type': 'stopped', 'tripId': 't1', 'reason': 'user'});
    await pump();
    expect(tracker.trip, isNull);

    sink.success(stateEvent());
    await pump();
    sink.success({'type': 'error', 'code': 'no_location_permission'});
    await pump();
    expect(tracker.trip, isNull);
    expect(tracker.lastError, 'no_location_permission');
  });

  test('stop clears the trip and calls native', () async {
    sink.success(stateEvent());
    await pump();
    await tracker.stop();
    expect(tracker.trip, isNull);
    expect(calls.any((c) => c.method == 'stop'), isTrue);
  });

  test('off route re-requests the route for the same destination', () async {
    LatLng? askedFrom;
    String? askedMode;
    tracker.rerouter = (from, mode) async {
      askedFrom = from;
      askedMode = mode;
      return adviceWith([option(id: 'other'), option()]);
    };
    sink.success(stateEvent());
    await pump();
    sink.success({
      'type': 'offRoute',
      'tripId': 't1',
      'lat': -7.7,
      'lng': 110.5,
    });
    await pump();
    await pump();
    expect(askedFrom, const LatLng(-7.7, 110.5));
    expect(askedMode, 'pedestrian');
    final update = calls.firstWhere((c) => c.method == 'updateRoute');
    final args = update.arguments as Map;
    expect((args['lats'] as List).first, -7.7);
    expect(args['distanceM'], 1200);
    expect(args['durationS'], 900);
  });

  test(
    'off route keeps the old route when the destination is not offered',
    () async {
      tracker.rerouter = (from, mode) async =>
          adviceWith([option(id: 'other')]);
      sink.success(stateEvent());
      await pump();
      sink.success({
        'type': 'offRoute',
        'tripId': 't1',
        'lat': -7.7,
        'lng': 110.5,
      });
      await pump();
      await pump();
      expect(calls.where((c) => c.method == 'updateRoute'), isEmpty);
      expect(tracker.trip?.rerouting, isFalse);
    },
  );

  test('reroute failures never leak the position into logs', () async {
    final logs = <String?>[];
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) => logs.add(message);
    tracker.rerouter = (from, mode) async =>
        throw Exception('GET /v1/route?lat=-7.7&lng=110.5');
    sink.success(stateEvent());
    await pump();
    sink.success({
      'type': 'offRoute',
      'tripId': 't1',
      'lat': -7.7,
      'lng': 110.5,
    });
    await pump();
    await pump();
    debugPrint = original;
    expect(logs.where((l) => l?.contains('-7.7') ?? false), isEmpty);
    expect(
      logs.any((l) => l?.contains('evac reroute failed') ?? false),
      isTrue,
    );
  });

  testWidgets('trip card shows a native start error until dismissed', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: EvacTripCard(tracker: tracker)),
      ),
    );
    expect(find.text(AppStrings.tripStartFailed), findsNothing);
    await tester.runAsync(() async {
      sink.success({'type': 'error', 'code': 'foreground_denied'});
      await pump();
    });
    await tester.pump();
    expect(find.text(AppStrings.tripStartFailed), findsOneWidget);
    await tester.tap(find.text(AppStrings.tripDismiss));
    await tester.pump();
    expect(find.text(AppStrings.tripStartFailed), findsNothing);
    expect(tracker.lastError, isEmpty);
  });

  testWidgets('trip card maps a location error and discloses rerouting', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: EvacTripCard(tracker: tracker)),
      ),
    );
    await tester.runAsync(() async {
      sink.success({'type': 'error', 'code': 'no_location_permission'});
      await pump();
    });
    await tester.pump();
    expect(find.text(AppStrings.tripNeedLocation), findsOneWidget);
    await tester.tap(find.text(AppStrings.tripDismiss));
    await tester.pump();
    await tester.runAsync(() async {
      sink.success(stateEvent());
      await pump();
    });
    await tester.pump();
    expect(find.textContaining(AppStrings.tripRerouteNote), findsOneWidget);
  });

  test('reroute is throttled', () async {
    var asked = 0;
    tracker.rerouter = (from, mode) async {
      asked++;
      return adviceWith([option()]);
    };
    sink.success(stateEvent());
    await pump();
    sink.success({
      'type': 'offRoute',
      'tripId': 't1',
      'lat': -7.7,
      'lng': 110.5,
    });
    await pump();
    await pump();
    sink.success({
      'type': 'offRoute',
      'tripId': 't1',
      'lat': -7.71,
      'lng': 110.5,
    });
    await pump();
    await pump();
    expect(asked, 1);
  });

  test('launch events reach the callback once', () async {
    EvacLaunch? got;
    var count = 0;
    replies['consumeLaunch'] = {'action': 'open_forum', 'forumId': 'merapi:p1'};
    tracker.onLaunch = (l) {
      got = l;
      count++;
    };
    sink.success({
      'type': 'launch',
      'action': 'open_forum',
      'forumId': 'merapi:p1',
      'destName': 'Posko Uji',
      'destId': 'p1',
      'kind': 'posko',
    });
    await pump();
    expect(got?.action, 'open_forum');
    expect(got?.forumId, 'merapi:p1');
    expect(count, 1);
  });

  test('init restores a running trip and a pending launch', () async {
    tracker.dispose();
    replies['state'] = stateEvent();
    replies['consumeLaunch'] = {
      'action': 'create_posko',
      'lat': -7.6,
      'lng': 110.4,
    };
    EvacLaunch? got;
    final fresh = EvacTracker(method: method, events: events, supported: true)
      ..onLaunch = (l) => got = l;
    await fresh.init();
    expect(fresh.trip?.destId, 'p1');
    expect(got?.action, 'create_posko');
    expect(got?.point, const LatLng(-7.6, 110.4));
    fresh.dispose();
    tracker = EvacTracker(method: method, events: events, supported: true);
  });
}
