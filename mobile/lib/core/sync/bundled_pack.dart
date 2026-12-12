import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';

/// Region pack shipped in the APK, used until the first successful sync.
Future<RegionPack?> loadBundledPack(String slug, [AssetBundle? bundle]) async {
  try {
    final raw = await (bundle ?? rootBundle).loadString(
      'assets/pack/$slug.json',
    );
    return RegionPack.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
  } on Object catch (e) {
    debugPrint('bundled pack unavailable: $e');
    return null;
  }
}
