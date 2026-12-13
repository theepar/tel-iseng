import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/identity/device_identity.dart';
import 'package:tel_iseng/core/network/api_client.dart';
import 'package:tel_iseng/core/storage/local_store.dart';

void main() {
  Future<LocalStore> store() async {
    SharedPreferences.setMockInitialValues({
      'siaga.profile.display_name': 'Raisa',
      'siaga.sos.contacts': '[]',
      'siaga.settings.animations': true,
    });
    return LocalStore.open();
  }

  test('deleting the account swaps the key and clears personal data', () async {
    final seen = <String>[];
    final local = await store();
    final data = AppData.offline(
      local,
      client: MockClient((request) async {
        seen.add('${request.method} ${request.url.path}');
        return http.Response(
          jsonEncode({'poskos_transferred': 2, 'poskos_closed': 1}),
          200,
        );
      }),
    );
    final before = data.identity.deviceId;
    final next = DeviceIdentity.ephemeral();

    final result = await data.deleteAccount(replacement: () async => next);

    expect(seen, ['DELETE /api/devices/me']);
    expect((result.transferred, result.closed), (2, 1));
    expect(data.identity.deviceId, next.deviceId);
    expect(data.identity.deviceId, isNot(before));
    expect(local.getString('profile.display_name'), isNull);
    expect(local.getString('sos.contacts'), isNull);
    expect(local.getBool('settings.animations'), isTrue);
  });

  test('a failed deletion keeps the account and the data', () async {
    final local = await store();
    final data = AppData.offline(
      local,
      client: MockClient(
        (request) async => http.Response('{"error":"internal"}', 500),
      ),
    );
    final before = data.identity.deviceId;

    await expectLater(
      data.deleteAccount(replacement: () async => DeviceIdentity.ephemeral()),
      throwsA(isA<ApiException>()),
    );

    expect(data.identity.deviceId, before);
    expect(local.getString('profile.display_name'), 'Raisa');
  });
}
