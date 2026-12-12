import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../../core/network/api_client.dart';
import '../../../core/config.dart';
import '../../../core/models/models.dart';
import '../../../core/storage/local_store.dart';

class ForumPage {
  const ForumPage(this.items, this.more);

  final List<ForumMessage> items;
  final bool more;
}

enum ForumEventType { message, ready, closed }

class ForumEvent {
  const ForumEvent(this.type, {this.message, this.more = false});

  final ForumEventType type;
  final ForumMessage? message;
  final bool more;
}

class ForumService {
  ForumService(this._api, this._store, {String? baseUrl})
    : _base = Uri.parse(baseUrl ?? AppConfig.apiBaseUrl);

  final ApiClient _api;
  final LocalStore _store;
  final Uri _base;

  static const _outboxKey = 'forum.outbox';
  static const _maxBackoff = Duration(seconds: 30);

  static String newClientId() {
    final r = Random.secure();
    return List<int>.generate(
      16,
      (_) => r.nextInt(256),
    ).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<ForumPage> messages(
    String forumId, {
    int after = 0,
    int limit = 50,
  }) async {
    final j = (await _api.get(
      '/api/forums/$forumId/messages',
      query: {'after': '$after', 'limit': '$limit'},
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
    String? clientId,
    int replyTo = 0,
  }) async {
    final j = (await _api.post(
      '/api/forums/$forumId/messages',
      body: {
        'client_id': clientId ?? newClientId(),
        'display_name': displayName.trim(),
        'text': text.trim(),
        if (replyTo > 0) 'reply_to': replyTo,
      },
    )).json;
    return j is Map ? ForumMessage.fromJson(j.cast<String, dynamic>()) : null;
  }

  Future<ForumMembers> members(String forumId) async {
    final j = (await _api.get(
      '/api/forums/$forumId/members',
      signed: true,
    )).json;
    if (j is! Map) return const ForumMembers([], true);
    final items = ((j['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => ForumMember.fromJson(e.cast<String, dynamic>()))
        .toList();
    return ForumMembers(items, j['locations_hidden'] == true);
  }

  Future<void> setPresence(
    String forumId, {
    required String displayName,
    LatLng? point,
  }) => _api.put(
    '/api/forums/$forumId/presence',
    body: {
      'share': point != null,
      if (point != null) ...{
        'display_name': displayName.trim(),
        'lat': point.latitude,
        'lng': point.longitude,
      },
    },
  );

  List<Map<String, dynamic>> get outbox => _store.getMapList(_outboxKey);

  Future<ForumMessage?> send(
    String forumId, {
    required String displayName,
    required String text,
    String? clientId,
    ForumQuote? replyTo,
  }) async {
    final id = clientId ?? newClientId();
    await _store.setJson(_outboxKey, [
      ...outbox,
      {
        'forum_id': forumId,
        'client_id': id,
        'display_name': displayName.trim(),
        'text': text.trim(),
        if (replyTo != null) ...{
          'reply_to': replyTo.id,
          'reply_name': replyTo.name,
          'reply_text': replyTo.text,
        },
      },
    ]);
    final sent = await flushOutbox();
    return sent[id];
  }

  Future<Map<String, ForumMessage>> flushOutbox() async {
    final pending = outbox;
    if (pending.isEmpty) return const {};
    final sent = <String, ForumMessage>{};
    final left = <Map<String, dynamic>>[];
    for (final item in pending) {
      final clientId = '${item['client_id']}';
      try {
        final m = await post(
          '${item['forum_id']}',
          displayName: '${item['display_name']}',
          text: '${item['text']}',
          clientId: clientId,
          replyTo: (item['reply_to'] as num?)?.toInt() ?? 0,
        );
        if (m != null) sent[clientId] = m;
      } on ApiException catch (e) {
        if (e.isNetwork || e.statusCode == 429 || e.statusCode >= 500) {
          left.add(item);
        } else {
          debugPrint('forum message dropped: $e');
        }
      }
    }
    await _store.setJson(_outboxKey, left);
    return sent;
  }

  Uri socketUri(String forumId, int after) {
    final scheme = _base.scheme == 'https' ? 'wss' : 'ws';
    return _base.replace(
      scheme: scheme,
      path: '/api/forums/$forumId/ws',
      queryParameters: {'after': '$after'},
    );
  }

  Stream<ForumEvent> watch(String forumId, {int after = 0}) {
    var lastId = after;
    var stopped = false;
    var attempt = 0;
    WebSocketChannel? channel;
    StreamSubscription<dynamic>? sub;
    Timer? retry;
    late final StreamController<ForumEvent> controller;

    void connect() {
      if (stopped) return;
      final ch = WebSocketChannel.connect(socketUri(forumId, lastId));
      channel = ch;
      void reconnect() {
        if (stopped) return;
        final wait = Duration(
          seconds: min(_maxBackoff.inSeconds, 1 << min(attempt, 5)),
        );
        attempt++;
        retry = Timer(wait, connect);
      }

      sub = ch.stream.listen(
        (data) {
          if (data is! String) return;
          Object? decoded;
          try {
            decoded = jsonDecode(data);
          } on FormatException {
            return;
          }
          if (decoded is! Map) return;
          switch (decoded['type']) {
            case 'message':
              final raw = decoded['message'];
              if (raw is! Map) return;
              final m = ForumMessage.fromJson(raw.cast<String, dynamic>());
              if (m.id > lastId) lastId = m.id;
              controller.add(ForumEvent(ForumEventType.message, message: m));
            case 'ready':
              attempt = 0;
              controller.add(
                ForumEvent(ForumEventType.ready, more: decoded['more'] == true),
              );
            case 'closed':
              stopped = true;
              controller.add(const ForumEvent(ForumEventType.closed));
              controller.close();
          }
        },
        onError: (Object e) => debugPrint('forum socket: $e'),
        onDone: reconnect,
        cancelOnError: true,
      );
    }

    controller = StreamController<ForumEvent>(
      onListen: connect,
      onCancel: () async {
        stopped = true;
        retry?.cancel();
        await sub?.cancel();
        await channel?.sink.close();
      },
    );
    return controller.stream;
  }
}
