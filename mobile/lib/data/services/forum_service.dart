import 'dart:math';

import '../api/api_client.dart';
import '../models/models.dart';

class ForumPage {
  const ForumPage(this.items, this.more);

  final List<ForumMessage> items;
  final bool more;
}

class ForumService {
  ForumService(this._api);

  final ApiClient _api;

  Future<ForumPage> messages(
    String forumId, {
    int after = 0,
    int limit = 50,
  }) async {
    final j = (await _api.get(
      '/api/forums/$forumId/messages',
      query: {'after': '$after', 'limit': '$limit'},
      signed: false,
    )).json;
    if (j is! Map) return const ForumPage([], false);
    final items = ((j['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => ForumMessage.fromJson(e.cast<String, dynamic>()))
        .toList();
    return ForumPage(items, j['more'] == true);
  }

  Future<ForumMessage?> post(
    String forumId, {
    required String displayName,
    required String text,
  }) async {
    final r = Random.secure();
    final clientId = List<int>.generate(
      16,
      (_) => r.nextInt(256),
    ).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    final j = (await _api.post(
      '/api/forums/$forumId/messages',
      body: {
        'client_id': clientId,
        'display_name': displayName.trim(),
        'text': text.trim(),
      },
    )).json;
    return j is Map ? ForumMessage.fromJson(j.cast<String, dynamic>()) : null;
  }
}
