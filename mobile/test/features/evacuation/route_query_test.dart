import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/network/api_client.dart';
import 'package:tel_iseng/core/identity/device_identity.dart';
import 'package:tel_iseng/features/evacuation/data/route_service.dart';
import 'package:tel_iseng/core/storage/local_store.dart';

void main() {
  const here = LatLng(-7.62, 110.43);

  test('empty profile sends only position, mode and limit', () {
    final q = RouteService.buildQuery(here);
    expect(q.keys, unorderedEquals(['lat', 'lng', 'mode', 'limit']));
    expect(q['lat'], '-7.620000');
    expect(q['limit'], '3');
  });

  test('profile and heading are encoded and clamped', () {
    final q = RouteService.buildQuery(
      here,
      limit: 9,
      profile: const EvacProfile(
        people: 900,
        needs: {'medical', 'water', 'accessible'},
      ),
      heading: 370,
    );
    expect(q['limit'], '5');
    expect(q['people'], '500');
    expect(q['needs'], 'accessible,water,medical');
    expect(q['heading'], '10.0');
  });

  test('empty needs and missing heading are omitted, never sent empty', () {
    final q = RouteService.buildQuery(
      here,
      profile: const EvacProfile(people: 0, needs: {}),
      heading: double.nan,
    );
    expect(q.containsKey('needs'), isFalse);
    expect(q.containsKey('people'), isFalse);
    expect(q.containsKey('heading'), isFalse);
  });

  test('profile is stored on the device and ignores unknown needs', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    final service = RouteService(
      ApiClient(identity: DeviceIdentity.ephemeral()),
      store,
    );
    expect(service.profile.isEmpty, isTrue);
    await service.saveProfile(const EvacProfile(people: 4, needs: {'power'}));
    final reloaded = RouteService(
      ApiClient(identity: DeviceIdentity.ephemeral()),
      store,
    ).profile;
    expect(reloaded, const EvacProfile(people: 4, needs: {'power'}));
    await store.setJson('profile.evac', {
      'people': 2,
      'needs': ['water', 'spa'],
    });
    expect(service.profile.needs, {'water'});
  });
}
