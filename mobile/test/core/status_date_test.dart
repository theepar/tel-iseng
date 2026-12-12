import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/identity/device_identity.dart';
import 'package:tel_iseng/core/network/api_client.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/core/sync/sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fetched = DateTime.utc(2026, 12, 10);
  final synced = DateTime.utc(2026, 12, 13);

  Future<SyncService> service({bool? stale}) async {
    const prefix = 'siaga.sync.magelang-sleman';
    SharedPreferences.setMockInitialValues({
      '$prefix.last_success': synced.millisecondsSinceEpoch ~/ 1000,
      if (stale != null)
        '$prefix.magma': jsonEncode({
          'fetched_at': fetched.toIso8601String(),
          'stale': stale,
          'volcano_levels': <Object>[],
        }),
    });
    return SyncService(
      ApiClient(identity: DeviceIdentity.ephemeral()),
      await LocalStore.open(),
    );
  }

  test('a current status is dated by the last sync', () async {
    final sync = await service(stale: false);
    expect(sync.statusAsOf!.isAtSameMomentAs(synced), isTrue);
  });

  test('a stale status keeps the date the server fetched it', () async {
    final sync = await service(stale: true);
    expect(sync.statusAsOf!.isAtSameMomentAs(fetched), isTrue);
  });

  test('no status means no date', () async {
    final sync = await service();
    expect(sync.statusAsOf, isNull);
  });
}
