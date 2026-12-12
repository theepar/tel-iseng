import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/identity/device_identity.dart';
import 'package:tel_iseng/core/network/api_client.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/core/sync/bundled_pack.dart';
import 'package:tel_iseng/core/sync/sync_service.dart';

import '../support/fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SyncService> service(Map<String, Object> saved) async {
    SharedPreferences.setMockInitialValues(saved);
    return SyncService(
      ApiClient(identity: DeviceIdentity.ephemeral()),
      await LocalStore.open(),
      bundledPack: await loadBundledPack('magelang-sleman'),
    );
  }

  test('first launch has shelters and contacts without internet', () async {
    final sync = await service({});
    expect(sync.pack!.shelters, isNotEmpty);
    expect(sync.pack!.contacts, isNotEmpty);
  });

  test('a synced pack wins over the bundled one', () async {
    final sync = await service({
      'siaga.sync.magelang-sleman.pack': jsonEncode(fixturePack()),
    });
    expect(sync.pack!.dataVersion, 'v1');
  });

  test('a missing bundled pack is not an error', () async {
    expect(await loadBundledPack('nowhere'), isNull);
  });
}
