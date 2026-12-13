import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../storage/local_store.dart';

const _lastFixKey = 'location.last';

Future<void> saveLastFix(LocalStore store, LatLng fix) =>
    store.setJson(_lastFixKey, [fix.latitude, fix.longitude]);

LatLng? readLastFix(LocalStore store) {
  if (!store.getBool('settings.precise_location', true)) return null;
  final value = store.getJson(_lastFixKey);
  if (value is! List || value.length != 2) return null;
  final lat = value[0], lng = value[1];
  return lat is num && lng is num
      ? LatLng(lat.toDouble(), lng.toDouble())
      : null;
}

Future<LatLng?> storedFix() async {
  try {
    final store = await LocalStore.open();
    await store.reload();
    return readLastFix(store);
  } catch (e) {
    debugPrint('last location unavailable: $e');
    return null;
  }
}
