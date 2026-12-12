import 'dart:math';

import '../../../core/network/api_client.dart';
import '../../../core/config.dart';
import '../../../core/storage/local_store.dart';

class SosService {
  SosService(
    this._api,
    this._store, {
    this.regionSlug = AppConfig.defaultRegionSlug,
  });

  final ApiClient _api;
  final LocalStore _store;
  final String regionSlug;

  static const _queueKey = 'sos.queue';

  static String newUuid() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  List<String> get _queue => ((_store.getJson(_queueKey) as List?) ?? const [])
      .whereType<String>()
      .toList();

  Future<bool> report() async {
    final id = newUuid();
    await _store.setJson(_queueKey, [..._queue, id]);
    return flush();
  }

  Future<bool> flush() async {
    final pending = _queue;
    if (pending.isEmpty) return true;
    final left = <String>[];
    for (final id in pending) {
      try {
        await _api.put('/api/regions/$regionSlug/sos-summaries/$id');
      } on ApiException catch (e) {
        if (e.isNetwork || e.statusCode == 429 || e.statusCode >= 500) {
          left.add(id);
        }
      }
    }
    await _store.setJson(_queueKey, left);
    return left.isEmpty;
  }
}
