@Tags(['backend'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/network/api_client.dart';
import 'package:tel_iseng/core/identity/device_identity.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/features/posko/data/forum_service.dart';
import 'package:tel_iseng/features/posko/data/posko_service.dart';
import 'package:tel_iseng/features/evacuation/data/route_service.dart';
import 'package:tel_iseng/features/sos/data/sos_service.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/core/sync/sync_service.dart';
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

    final forums = ForumService(apiA, store, baseUrl: base);
    final poskos = PoskoService(apiA);

    await expectLater(
      poskos.create(PoskoDraft(name: 'Posko Luar Wilayah', lat: 0, lng: 0)),
      throwsA(
        isA<ApiException>().having((e) => e.code, 'code', 'out_of_region'),
      ),
    );

    final inside = await poskos.hazardCheck(-7.56, 110.44);
    expect(inside.insideHazard, isTrue);
    final risky = PoskoDraft(name: 'Posko Uji Bahaya', lat: -7.56, lng: 110.44);
    final first = await poskos.create(risky);
    expect(first.needsConfirm, isTrue);
    expect(first.hazard!.message, isNotEmpty);
    final confirmed = await poskos.create(risky, confirmHazard: true);
    expect(confirmed.posko, isNotNull);

    final draft = PoskoDraft(
      name: 'Posko Uji Aman',
      lat: -7.75,
      lng: 110.40,
      needs: 'Air, Selimut',
      capacity: 40,
    );
    final created = (await poskos.create(draft)).posko!;
    final again = (await poskos.create(draft)).posko!;
    expect(again.id, created.id);
    expect((await poskos.mine()).map((p) => p.id), contains(created.id));
    final updated = await poskos.update(created.id, needs: 'Air');
    expect(updated.needs, 'Air');

    await sync.sync();
    final waitStart = DateTime.now();
    while (!sync.forums.any((f) => f.poskoId == created.id) &&
        DateTime.now().difference(waitStart) < const Duration(seconds: 90)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      await sync.sync();
    }
    final forum = sync.forums.firstWhere((f) => f.poskoId == created.id);
    final events = <ForumEvent>[];
    final ready = Completer<void>();
    final live = Completer<void>();
    final sub = forums.watch(forum.id).listen((e) {
      events.add(e);
      if (e.type == ForumEventType.ready && !ready.isCompleted) {
        ready.complete();
      }
      if (e.type == ForumEventType.message &&
          e.message!.text == 'Butuh air bersih' &&
          !live.isCompleted) {
        live.complete();
      }
    });
    await ready.future.timeout(const Duration(seconds: 10));
    final clientId = ForumService.newClientId();
    final sent = await forums.send(
      forum.id,
      displayName: 'Relawan',
      text: 'Butuh air bersih',
      clientId: clientId,
    );
    expect(sent, isNotNull);
    await live.future.timeout(const Duration(seconds: 10));
    final dup = await forums.post(
      forum.id,
      displayName: 'Relawan',
      text: 'Butuh air bersih',
      clientId: clientId,
    );
    expect(dup!.id, sent!.id);
    expect(forums.outbox, isEmpty);

    final archived = await poskos.archive(created.id);
    expect(archived.published, isFalse);
    await Future<void>.delayed(const Duration(seconds: 1));
    await sub.cancel();
    expect(events.any((e) => e.type == ForumEventType.message), isTrue);

    try {
      final advice = await RouteService(
        apiA,
        store,
      ).advice(const LatLng(-7.62, 110.43));
      expect(advice.options.isNotEmpty || advice.suggestPosko != null, isTrue);
    } on ApiException catch (e) {
      expect(
        e.statusCode,
        503,
        reason: 'routing engine not configured locally',
      );
    }
  }, skip: base == null ? 'set BACKEND_URL' : false);
}
