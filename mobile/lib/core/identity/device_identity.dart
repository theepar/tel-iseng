import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pointycastle/export.dart';

class DeviceIdentity {
  DeviceIdentity._(this._privateKey, this.publicKey, this.deviceId);

  static const _storageKey = 'device_private_key_v1';
  static const _publicStorageKey = 'device_public_key_v1';
  static const _signPrefix = 'tel-iseng-v1';
  static final _curve = ECCurve_secp256r1();

  final ECPrivateKey _privateKey;

  final Uint8List publicKey;

  final String deviceId;

  String get publicKeyBase64 => base64.encode(publicKey);

  static Future<DeviceIdentity> loadOrCreate(
    FlutterSecureStorage storage,
  ) async {
    final stored = await storage.read(key: _storageKey);
    if (stored != null && stored.isNotEmpty) {
      final d = BigInt.parse(stored, radix: 16);
      final cached = await _readPublic(storage);
      if (cached != null) {
        return DeviceIdentity._(
          ECPrivateKey(d, _curve),
          cached,
          deviceIdFor(cached),
        );
      }
      final identity = _fromPrivate(d);
      await _writePublic(storage, identity);
      return identity;
    }
    final d = _generate();
    await storage.write(key: _storageKey, value: d.toRadixString(16));
    final identity = _fromPrivate(d);
    await _writePublic(storage, identity);
    return identity;
  }

  static Future<Uint8List?> _readPublic(FlutterSecureStorage storage) async {
    try {
      final raw = await storage.read(key: _publicStorageKey);
      if (raw == null || raw.isEmpty) return null;
      final bytes = base64.decode(raw);
      if (bytes.length != 65 || bytes.first != 0x04) return null;
      return Uint8List.fromList(bytes);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writePublic(
    FlutterSecureStorage storage,
    DeviceIdentity identity,
  ) async {
    try {
      await storage.write(
        key: _publicStorageKey,
        value: identity.publicKeyBase64,
      );
    } catch (_) {
      return;
    }
  }

  static Future<void> forget(FlutterSecureStorage storage) async {
    await storage.delete(key: _storageKey);
    await storage.delete(key: _publicStorageKey);
  }

  static DeviceIdentity ephemeral() => _fromPrivate(_generate());

  static BigInt _generate() {
    final generator = ECKeyGenerator()
      ..init(
        ParametersWithRandom(ECKeyGeneratorParameters(_curve), _secureRandom()),
      );
    final pair = generator.generateKeyPair();
    return pair.privateKey.d!;
  }

  static DeviceIdentity _fromPrivate(BigInt d) {
    final q = _curve.G * d;
    final pub = Uint8List.fromList(q!.getEncoded(false));
    return DeviceIdentity._(ECPrivateKey(d, _curve), pub, deviceIdFor(pub));
  }

  static String deviceIdFor(Uint8List uncompressedPublicKey) {
    final sum = crypto.sha256.convert(uncompressedPublicKey).bytes;
    return base32NoPad(Uint8List.fromList(sum)).toLowerCase().substring(0, 16);
  }

  static String stringToSign({
    required String method,
    required String requestUri,
    required String timestamp,
    required String deviceId,
    required List<int> body,
  }) {
    final hash = crypto.sha256.convert(body).toString();
    return [
      _signPrefix,
      method,
      requestUri,
      timestamp,
      deviceId,
      hash,
    ].join('\n');
  }

  Uint8List sign(List<int> message) {
    final signer = ECDSASigner(SHA256Digest())
      ..init(
        true,
        ParametersWithRandom(
          PrivateKeyParameter<ECPrivateKey>(_privateKey),
          _random,
        ),
      );
    final sig =
        signer.generateSignature(Uint8List.fromList(message)) as ECSignature;
    return _derSignature(sig.r, sig.s);
  }

  Map<String, String> signHeaders({
    required String method,
    required String requestUri,
    required List<int> body,
    DateTime? now,
  }) {
    final ts = ((now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000)
        .toString();
    final text = stringToSign(
      method: method,
      requestUri: requestUri,
      timestamp: ts,
      deviceId: deviceId,
      body: body,
    );
    return {
      'X-Device-Id': deviceId,
      'X-Timestamp': ts,
      'X-Signature': base64.encode(sign(utf8.encode(text))),
    };
  }

  static final SecureRandom _random = _secureRandom();

  static SecureRandom _secureRandom() {
    final random = Random.secure();
    final seed = Uint8List.fromList(
      List.generate(32, (_) => random.nextInt(256)),
    );
    return FortunaRandom()..seed(KeyParameter(seed));
  }

  static Uint8List _derSignature(BigInt r, BigInt s) {
    final ri = _derInt(r);
    final si = _derInt(s);
    final body = [...ri, ...si];
    return Uint8List.fromList([0x30, ..._derLength(body.length), ...body]);
  }

  static List<int> _derInt(BigInt v) {
    var bytes = _unsignedBytes(v);
    if (bytes.isEmpty) bytes = [0];
    if (bytes.first & 0x80 != 0) bytes = [0, ...bytes];
    return [0x02, ..._derLength(bytes.length), ...bytes];
  }

  static List<int> _derLength(int n) {
    if (n < 0x80) return [n];
    final out = <int>[];
    var v = n;
    while (v > 0) {
      out.insert(0, v & 0xff);
      v >>= 8;
    }
    return [0x80 | out.length, ...out];
  }

  static List<int> _unsignedBytes(BigInt v) {
    final out = <int>[];
    var x = v;
    while (x > BigInt.zero) {
      out.insert(0, (x & BigInt.from(0xff)).toInt());
      x >>= 8;
    }
    return out;
  }
}

const _b32Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

String base32NoPad(Uint8List data) {
  final out = StringBuffer();
  var buffer = 0;
  var bits = 0;
  for (final byte in data) {
    buffer = (buffer << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      out.write(_b32Alphabet[(buffer >> (bits - 5)) & 31]);
      bits -= 5;
    }
  }
  if (bits > 0) {
    out.write(_b32Alphabet[(buffer << (5 - bits)) & 31]);
  }
  return out.toString();
}
