import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/utils/format.dart';
import 'package:tel_iseng/core/identity/device_identity.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/sync/alert_verifier.dart';

void main() {
  test('identical requests get different signatures', () {
    final id = DeviceIdentity.ephemeral();
    final now = DateTime.utc(2026, 12, 11);
    final a = id.signHeaders(
      method: 'POST',
      requestUri: '/x',
      body: [1],
      now: now,
    );
    final b = id.signHeaders(
      method: 'POST',
      requestUri: '/x',
      body: [1],
      now: now,
    );
    expect(a['X-Signature'], isNot(b['X-Signature']));
  });

  test('posko forum id uses server value, else slug and id', () {
    final base = {'id': 'community-abc', 'region_slug': 'magelang-sleman'};
    expect(
      CommunityPosko.fromJson(base).forumId,
      'magelang-sleman:community-abc',
    );
    expect(
      CommunityPosko.fromJson({...base, 'forum_id': 'x:y'}).forumId,
      'x:y',
    );
  });

  test('device id is 16 lowercase base32 chars', () {
    final id = DeviceIdentity.ephemeral().deviceId;
    expect(id, matches(RegExp(r'^[a-z2-7]{16}$')));
  });

  test('alert verifier accepts valid and rejects tampered payloads', () async {
    final algo = Ed25519();
    final pair = await algo.newKeyPair();
    final pub = await pair.extractPublicKey();
    final payload = utf8.encode(
      jsonEncode({
        'v': 1,
        'id': 'a1',
        'kind': 'earthquake',
        'ts': 1700000000,
        'exp': 1700003600,
        'mag': 5.1,
        'lat': -7.9,
        'lng': 110.3,
        'src': 'magma',
      }),
    );
    final sig = await algo.sign(payload, keyPair: pair);
    final verifier = AlertVerifier(base64Encode(pub.bytes));
    final ok = await verifier.verify({
      'seq': 3,
      'payload': base64Encode(payload),
      'sig': base64Encode(sig.bytes),
    });
    expect(ok, isNotNull);
    expect(ok!.magnitude, 5.1);
    expect(ok.seq, 3);
    final tampered = List<int>.of(payload)..[payload.length - 3] ^= 1;
    final bad = await verifier.verify({
      'seq': 4,
      'payload': base64Encode(tampered),
      'sig': base64Encode(sig.bytes),
    });
    expect(bad, isNull);
  });

  test('magma times without zone are WIB', () {
    final t = parseMagmaTime('2026-12-10 11:20:00')!;
    expect(t.toUtc().hour, 4);
    expect(parseMagmaTime('2026-12-10T04:20:00Z')!.toUtc().hour, 4);
    expect(parseMagmaTime(''), isNull);
  });
}
