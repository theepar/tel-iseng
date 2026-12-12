import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('tel_iseng/maps');

Future<bool> openInGoogleMaps(double lat, double lng) async {
  try {
    return await _channel.invokeMethod<bool>('open', {
          'lat': lat,
          'lng': lng,
        }) ??
        false;
  } catch (e) {
    debugPrint('open maps failed: $e');
    return false;
  }
}

Future<bool> showInGoogleMaps(
  double lat,
  double lng, {
  String label = '',
}) async {
  try {
    return await _channel.invokeMethod<bool>('show', {
          'lat': lat,
          'lng': lng,
          'label': label,
        }) ??
        false;
  } catch (e) {
    debugPrint('show maps failed: $e');
    return false;
  }
}

Future<bool> openWebLink(String url) async {
  try {
    return await _channel.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
  } catch (e) {
    debugPrint('open link failed: $e');
    return false;
  }
}
