@Tags(['backend'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/data/api/api_client.dart';
import 'package:tel_iseng/data/identity/device_identity.dart';
import 'package:tel_iseng/data/services/forum_service.dart';
import 'package:tel_iseng/data/services/sos_service.dart';
import 'package:tel_iseng/data/store/local_store.dart';
import 'package:tel_iseng/data/sync/sync_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class _MemStorage extends FlutterSecureStorage {
  _MemStorage();
  final Map<String, String> _m = {};
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _m[key];
  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value != null) _m[key] = value;
  }
}

void main() {
  final base = Platform.environment['BACKEND_URL'];

  test('full backend flow', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    final a = await DeviceIdentity.loadOrCreate(_MemStorage());
    final apiA = ApiClient(identity: a, baseUrl: base);

    final sync = SyncService(apiA, store);
    final r = await sync.sync();
    expect(r.error, isNull);
    expect(sync.pack, isNotNull);
    expect(sync.pack!.shelters, isNotEmpty);
    expect((await sync.sync()).changed, isFalse);

    expect(await SosService(apiA, store).report(), isTrue);
    expect(await sync.sosCountLast24h(), greaterThanOrEqualTo(1));

    if (sync.forums.isNotEmpty) {
      final forum = sync.forums.first;
      final posted = await ForumService(apiA)
          .post(forum.id, displayName: 'Relawan', text: 'Butuh air bersih');
      expect(posted, isNotNull);
      final page = await ForumService(apiA).messages(forum.id);
      expect(page.items.any((m) => m.text == 'Butuh air bersih'), isTrue);
    }
  }, skip: base == null ? 'set BACKEND_URL' : false);
}
