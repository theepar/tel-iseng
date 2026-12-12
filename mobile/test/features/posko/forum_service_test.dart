import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/identity/device_identity.dart';
import 'package:tel_iseng/core/network/api_client.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/features/posko/data/forum_service.dart';

void main() {
  late LocalStore store;
  final calls = <String>[];
  var online = true;
  var renameStatus = 204;
  Completer<http.Response>? heldSend;

  Future<http.Response> handle(http.Request request) async {
    if (!online) throw http.ClientException('offline');
    if (request.url.path == '/api/devices/register') {
      return http.Response('{}', 200);
    }
    final name = (jsonDecode(request.body) as Map)['display_name'];
    calls.add('${request.method} ${request.url.path} $name');
    if (request.url.path == '/api/forums/name') {
      return http.Response('', renameStatus);
    }
    final held = heldSend;
    if (held != null) return held.future;
    return http.Response(
      '{"id":1,"name":"$name","tag":"AAAA","text":"halo","created_at":1}',
      201,
    );
  }

  ForumService service({String baseUrl = 'http://127.0.0.1:9'}) => ForumService(
    ApiClient(
      identity: DeviceIdentity.ephemeral(),
      baseUrl: 'http://127.0.0.1:9',
      client: MockClient(handle),
    ),
    store,
    baseUrl: baseUrl,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await LocalStore.open();
    calls.clear();
    online = true;
    renameStatus = 204;
    heldSend = null;
  });

  test('a new name reaches queued messages and waits for network', () async {
    final forums = service();
    online = false;
    await forums.send('x:1', displayName: 'Raisa', text: 'halo');
    await forums.rename('Raisa-123');
    expect(forums.outbox.single['display_name'], 'Raisa-123');
    expect(calls, isEmpty);

    online = true;
    await forums.flushOutbox();
    expect(calls, [
      'PUT /api/forums/name Raisa-123',
      'POST /api/forums/x:1/messages Raisa-123',
    ]);
    expect(forums.outbox, isEmpty);

    calls.clear();
    await forums.flushOutbox();
    expect(calls, isEmpty);
  });

  test('a rejected name is not sent again', () async {
    final forums = service();
    renameStatus = 400;
    await forums.rename('Raisa');
    await forums.flushOutbox();
    expect(calls, ['PUT /api/forums/name Raisa']);
  });

  test('a rename during a send goes after it', () async {
    final forums = service();
    heldSend = Completer<http.Response>();
    final sending = forums.send('x:1', displayName: 'Raisa', text: 'halo');
    await pumpEventQueue();
    final renaming = forums.rename('Raisa-123');
    await pumpEventQueue();
    expect(calls, ['POST /api/forums/x:1/messages Raisa']);

    heldSend!.complete(http.Response('{"error":"internal"}', 500));
    await sending;
    await renaming;
    expect(calls.last, 'PUT /api/forums/name Raisa-123');
    expect(forums.outbox.single['display_name'], 'Raisa-123');
  });

  test('the live feed reconnects after a failed connection', () async {
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      requests++;
      if (requests == 1) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {});
      socket.add(jsonEncode({'type': 'ready', 'more': false}));
    });
    final forums = service(baseUrl: 'http://127.0.0.1:${server.port}');
    final event = await forums
        .watch('x:1')
        .first
        .timeout(const Duration(seconds: 10));
    expect(event.type, ForumEventType.ready);
    expect(requests, 2);
  });

  test('the live feed reports a new name', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {});
      socket.add(
        jsonEncode({
          'type': 'renamed',
          'name': 'Rai',
          'ids': [1, 3],
        }),
      );
    });
    final forums = service(baseUrl: 'http://127.0.0.1:${server.port}');
    final event = await forums
        .watch('x:1')
        .first
        .timeout(const Duration(seconds: 10));
    expect(event.type, ForumEventType.renamed);
    expect(event.name, 'Rai');
    expect(event.ids, {1, 3});
  });
}
