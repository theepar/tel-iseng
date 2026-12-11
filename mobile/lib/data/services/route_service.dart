import 'package:latlong2/latlong.dart';

import '../api/api_client.dart';
import '../config.dart';
import '../models/models.dart';
import '../store/local_store.dart';

class RouteService {
  RouteService(
    this._api,
    this._store, {
    this.regionSlug = AppConfig.defaultRegionSlug,
  }) {
    final cached = _store.getMap(_key);
    final at = _store.getInt('$_key.at');
    if (cached != null && at > 0) {
      last = RouteAdvice.fromJson(
        cached,
        fetchedAt: DateTime.fromMillisecondsSinceEpoch(at * 1000),
      );
    }
  }

  final ApiClient _api;
  final LocalStore _store;
  final String regionSlug;
  RouteAdvice? last;

  String get _key => 'route_advice.$regionSlug';

  Future<RouteAdvice> advice(
    LatLng from, {
    String mode = 'auto',
    int limit = 3,
  }) async {
    final j = (await _api.get(
      '/api/regions/$regionSlug/route-advice',
      query: {
        'lat': from.latitude.toStringAsFixed(6),
        'lng': from.longitude.toStringAsFixed(6),
        'mode': mode,
        'limit': '$limit',
      },
    )).json;
    if (j is! Map) throw ApiException(0, 'bad_response');
    final raw = j.cast<String, dynamic>();
    final now = DateTime.now();
    last = RouteAdvice.fromJson(raw, fetchedAt: now);
    await _store.setJson(_key, raw);
    await _store.setInt('$_key.at', now.millisecondsSinceEpoch ~/ 1000);
    return last!;
  }
}
