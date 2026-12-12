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

enum ForumEventType { message, ready, closed, renamed }

class ForumEvent {
  const ForumEvent(
    this.type, {
    this.message,
    this.more = false,
    this.name = '',
    this.ids = const {},
  });

  final ForumEventType type;
  final ForumMessage? message;
  final bool more;
  final String name;
  final Set<int> ids;
}

class ForumService {
  ForumService(this._api, this._store, {String? baseUrl})
    : _base = Uri.parse(baseUrl ?? AppConfig.apiBaseUrl);

  final ApiClient _api;
  final LocalStore _store;
  final Uri _base;

  static const _outboxKey = 'forum.outbox';
  static const _renameKey = 'forum.rename';
  static const _maxBackoff = Duration(seconds: 30);

  final _inFlight = <Future<void>>{};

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

  Future<void> rename(String displayName) async {
    final name = displayName.trim();
    await _store.setString(_renameKey, name);
    await _store.setJson(_outboxKey, [
      for (final item in outbox) {...item, 'display_name': name},
    ]);
    await _track(Future.wait([..._inFlight]).then((_) => _sendRename()));
  }

  Future<void> _sendRename() async {
    final name = _store.getString(_renameKey);
    if (name == null) return;
    try {
      await _api.put('/api/forums/name', body: {'display_name': name});
    } on ApiException catch (e) {
      if (_canRetry(e)) return;
      debugPrint('forum rename dropped: $e');
    }
    if (_store.getString(_renameKey) == name) await _store.remove(_renameKey);
  }

  static bool _canRetry(ApiException e) =>
      e.isNetwork || e.statusCode == 429 || e.statusCode >= 500;

  Future<T> _track<T>(Future<T> run) {
    late final Future<void> settled;
    settled = run
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _inFlight.remove(settled));
    _inFlight.add(settled);
    return run;
  }

  Future<Map<String, ForumMessage>> flushOutbox() => _track(_flush());

  Future<Map<String, ForumMessage>> _flush() async {
    await _sendRename();
    final pending = outbox;
    if (pending.isEmpty) return const {};
    final sent = <String, ForumMessage>{};
    final done = <String>{};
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
        done.add(clientId);
      } on ApiException catch (e) {
        if (_canRetry(e)) continue;
        debugPrint('forum message dropped: $e');
        done.add(clientId);
      }
    }
    await _store.setJson(_outboxKey, [
      for (final item in outbox)
        if (!done.contains('${item['client_id']}')) item,
    ]);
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
            case 'renamed':
              final ids = decoded['ids'];
              controller.add(
                ForumEvent(
                  ForumEventType.renamed,
                  name: '${decoded['name']}',
                  ids: {
                    if (ids is List)
                      for (final id in ids.whereType<num>()) id.toInt(),
                  },
                ),
              );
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
