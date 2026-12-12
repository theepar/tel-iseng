import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/features/evacuation/data/nav_session.dart';

const _route = NavRoute(
  destId: 'barak',
  points: [LatLng(-8.0, 115.0), LatLng(-8.0, 115.001), LatLng(-7.999, 115.001)],
  steps: [
    RouteStep(
      kind: 'depart',
      instruction: 'Mulai perjalanan',
      street: '',
      distanceM: 110,
      index: 0,
    ),
    RouteStep(
      kind: 'left',
      instruction: 'Belok kiri',
      street: 'Jalan Raya',
      distanceM: 111,
      index: 1,
    ),
    RouteStep(
      kind: 'arrive',
      instruction: 'Tiba di tujuan',
      street: '',
      distanceM: 0,
      index: 2,
    ),
  ],
);

void main() {
  test('follows the real position and reroutes only off the path', () async {
    final at = ValueNotifier<LatLng?>(const LatLng(-8.0, 115.0002));
    var reroutes = 0;
    final session = NavSession(
      route: _route,
      source: at,
      position: () => at.value,
      reroute: (current, from) async {
        reroutes++;
        return null;
      },
    );
    addTearDown(session.dispose);

    expect(session.nextStep, 1);
    expect(session.toNextStepM, closeTo(88, 4));
    expect(session.offRoute, isFalse);

    at.value = const LatLng(-7.9995, 115.001);
    expect(session.nextStep, 2);
    expect(session.remainingM, closeTo(55, 4));
    expect(reroutes, 0);

    at.value = const LatLng(-7.999, 115.001);
    expect(session.arrived, isTrue);

    at.value = const LatLng(-7.997, 115.0);
    await Future<void>.delayed(Duration.zero);
    at.value = const LatLng(-7.996, 115.0);
    await Future<void>.delayed(Duration.zero);
    expect(session.offRoute, isTrue);
    expect(reroutes, 1);
  });
}
