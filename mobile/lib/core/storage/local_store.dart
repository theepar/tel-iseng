import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class LocalStore {
  LocalStore(this._prefs);

  final SharedPreferences _prefs;

  static Future<LocalStore> open() async =>
      LocalStore(await SharedPreferences.getInstance());

  static const _prefix = 'siaga.';

  Future<void> reload() => _prefs.reload();

  String? getString(String key) => _prefs.getString('$_prefix$key');

  Future<void> setString(String key, String? value) async {
    if (value == null) {
      await _prefs.remove('$_prefix$key');
    } else {
      await _prefs.setString('$_prefix$key', value);
    }
  }

  int getInt(String key, [int fallback = 0]) =>
      _prefs.getInt('$_prefix$key') ?? fallback;

  Future<void> setInt(String key, int value) =>
      _prefs.setInt('$_prefix$key', value);

  bool getBool(String key, [bool fallback = false]) =>
      _prefs.getBool('$_prefix$key') ?? fallback;

  Future<void> setBool(String key, bool value) =>
      _prefs.setBool('$_prefix$key', value);

  Object? getJson(String key) {
    final raw = getString(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  Future<void> setJson(String key, Object? value) =>
      setString(key, value == null ? null : jsonEncode(value));

  Map<String, dynamic>? getMap(String key) {
    final v = getJson(key);
    return v is Map ? v.cast<String, dynamic>() : null;
  }

  List<Map<String, dynamic>> getMapList(String key) {
    final v = getJson(key);
    return v is List
        ? v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
        : [];
  }

  Future<void> remove(String key) => _prefs.remove('$_prefix$key');
}
