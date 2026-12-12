import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../models/models.dart';

class AlertVerifier {
  AlertVerifier(String publicKeyBase64)
    : _key = SimplePublicKey(
        base64Decode(publicKeyBase64),
        type: KeyPairType.ed25519,
      );

  final SimplePublicKey _key;
  final _algorithm = Ed25519();

  Future<Alert?> verify(Map<String, dynamic> signed) async {
    final payloadB64 = signed['payload'];
    final sigB64 = signed['sig'];
    final seq = signed['seq'];
    if (payloadB64 is! String || sigB64 is! String || seq is! num) return null;
    try {
      final payload = base64Decode(payloadB64);
      final ok = await _algorithm.verify(
        payload,
        signature: Signature(base64Decode(sigB64), publicKey: _key),
      );
      if (!ok) return null;
      final decoded = jsonDecode(utf8.decode(payload));
      if (decoded is! Map) return null;
      return Alert.fromPayload(seq.toInt(), decoded.cast<String, dynamic>());
    } on FormatException {
      return null;
    }
  }
}
