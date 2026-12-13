import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'maps_launcher.dart';

const _channel = MethodChannel('tel_iseng/sos');

Future<bool> composeSms(List<String> numbers, String body) async {
  try {
    return await _channel.invokeMethod<bool>('sms', {
          'numbers': numbers,
          'body': body,
        }) ??
        false;
  } catch (e) {
    debugPrint('open sms failed: $e');
    return false;
  }
}

Future<bool> shareText(String text) async {
  try {
    return await _channel.invokeMethod<bool>('share', {'text': text}) ?? false;
  } catch (e) {
    debugPrint('share failed: $e');
    return false;
  }
}

Future<String> lookUpPlaceName(double lat, double lng) async {
  try {
    return await _channel
            .invokeMethod<String>('place', {'lat': lat, 'lng': lng})
            .timeout(const Duration(seconds: 6)) ??
        '';
  } catch (e) {
    debugPrint('place lookup failed: $e');
    return '';
  }
}

Future<({String name, String phone})?> pickPhoneContact() async {
  try {
    final picked = await _channel.invokeMapMethod<String, String>('pick');
    if (picked == null) return null;
    return (name: picked['name'] ?? '', phone: picked['phone'] ?? '');
  } catch (e) {
    debugPrint('pick contact failed: $e');
    return null;
  }
}

Future<bool> openWhatsApp(String phone, String text) => openWebLink(
  'https://wa.me/${phone.replaceAll('+', '')}?text=${Uri.encodeComponent(text)}',
);
