import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../storage/local_store.dart';
import 'push_background.dart';

abstract class PushTransport {
  Future<bool> init();
  Future<void> subscribe(String topic);
  Future<void> unsubscribe(String topic);
  Stream<Map<String, String>> get messages;
}

class DisabledPushTransport implements PushTransport {
  const DisabledPushTransport();

  @override
  Future<bool> init() async => false;

  @override
  Future<void> subscribe(String topic) async {}

  @override
  Future<void> unsubscribe(String topic) async {}

  @override
  Stream<Map<String, String>> get messages => const Stream.empty();
}

class FirebasePushTransport implements PushTransport {
  bool _ready = false;

  @override
  Future<bool> init() async {
    if (_ready) return true;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(pushBackgroundHandler);
      _ready = true;
    } catch (e) {
      debugPrint('push unavailable: $e');
    }
    return _ready;
  }

  @override
  Future<void> subscribe(String topic) =>
      FirebaseMessaging.instance.subscribeToTopic(topic);

  @override
  Future<void> unsubscribe(String topic) =>
      FirebaseMessaging.instance.unsubscribeFromTopic(topic);

  @override
  Stream<Map<String, String>> get messages => FirebaseMessaging.onMessage.map(
    (m) => m.data.map((k, v) => MapEntry(k, '$v')),
  );
}

class PushService {
  PushService({PushTransport? transport, this.store})
    : _transport = transport ?? _defaultTransport();

  PushService.disabled()
    : _transport = const DisabledPushTransport(),
      store = null;

  static PushTransport _defaultTransport() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? FirebasePushTransport()
      : const DisabledPushTransport();

  static const String topicKey = 'push.topic';

  final PushTransport _transport;
  final LocalStore? store;
  StreamSubscription<Map<String, String>>? _sub;
  Future<bool>? _starting;
  bool _available = false;
  String _topic = '';

  bool get available => _available;
  String get topic => _topic;

  static String topicFor(String regionSlug) => 'region-$regionSlug';

  Future<bool> start({
    required String regionSlug,
    required Future<void> Function() onWake,
  }) async {
    final pending = _starting;
    if (pending != null) return pending;
    if (_available) return true;
    final starting = _connect(regionSlug, onWake);
    _starting = starting;
    try {
      return await starting;
    } finally {
      _starting = null;
    }
  }

  Future<bool> _connect(
    String regionSlug,
    Future<void> Function() onWake,
  ) async {
    _available = await _transport.init();
    if (!_available) return false;
    _sub = _transport.messages.listen((data) {
      if (isWake(data)) unawaited(onWake());
    });
    final topic = topicFor(regionSlug);
    try {
      final previous = store?.getString(topicKey) ?? '';
      if (previous.isNotEmpty && previous != topic) {
        await _transport.unsubscribe(previous);
      }
      await _transport.subscribe(topic);
      await store?.setString(topicKey, topic);
      _topic = topic;
    } catch (e) {
      debugPrint('push subscribe failed: $e');
    }
    return true;
  }

  static bool isWake(Map<String, String> data) => isAlertWake(data);

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }
}
