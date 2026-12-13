import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/features/posko/presentation/nearby_chat_screen.dart';

void main() {
  testWidgets(
    'pairs with the selected peer and exchanges text through Bluetooth',
    (tester) async {
      const methods = MethodChannel('tel_iseng/nearby_chat');
      const events = EventChannel('tel_iseng/nearby_chat_events');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      late MockStreamHandlerEventSink sink;
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, stream) {
            sink = stream;
          },
        ),
      );
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        return switch (call.method) {
          'status' => {
            'supported': true,
            'allowed': true,
            'enabled': true,
            'devices': [
              {'id': 'paired-phone', 'name': 'HP Posko'},
            ],
          },
          _ => null,
        };
      });
      addTearDown(() {
        messenger.setMockStreamHandler(events, null);
        messenger.setMockMethodCallHandler(methods, null);
      });
      await tester.pumpWidget(const MaterialApp(home: NearbyChatScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Perangkat pasangan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HP Posko').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sambungkan'));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'connect');
      expect(calls.last.arguments, {'id': 'paired-phone'});

      sink.success({'type': 'connected'});
      await tester.pumpAndSettle();
      expect(find.text('Terhubung ke HP Posko'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Bawa air');
      await tester.tap(find.byTooltip('Kirim pesan'));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'send');
      expect(calls.last.arguments, {'text': 'Bawa air'});
      sink.success({'type': 'message', 'text': 'Saya ke posko'});
      await tester.pumpAndSettle();
      expect(find.text('Bawa air'), findsOneWidget);
      expect(find.text('Saya ke posko'), findsOneWidget);

      sink.success({'type': 'disconnected'});
      await tester.pumpAndSettle();
      expect(find.text('Sambungan terputus.'), findsOneWidget);
      expect(find.byTooltip('Kirim pesan'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'scans BLE and Wi-Fi Direct peers and connects over Wi-Fi Direct',
    (tester) async {
      const methods = MethodChannel('tel_iseng/nearby_chat');
      const events = EventChannel('tel_iseng/nearby_chat_events');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      late MockStreamHandlerEventSink sink;
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, stream) {
            sink = stream;
          },
        ),
      );
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        return switch (call.method) {
          'status' => {
            'supported': true,
            'allowed': true,
            'enabled': true,
            'wifiSupported': true,
            'wifiEnabled': true,
            'scanning': false,
            'devices': const [],
          },
          'scan' => true,
          _ => null,
        };
      });
      addTearDown(() {
        messenger.setMockStreamHandler(events, null);
        messenger.setMockMethodCallHandler(methods, null);
      });

      await tester.pumpWidget(const MaterialApp(home: NearbyChatScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pindai sekitar'));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'scan');

      sink.success({
        'type': 'devices',
        'devices': [
          {'id': 'ble:11:22', 'name': 'Galaxy S24', 'transport': 'ble', 'rssi': -48},
          {'id': 'wifi:aa:bb', 'name': 'Redmi Note 12', 'transport': 'wifi'},
        ],
      });
      await tester.pumpAndSettle();

      await tester.tap(find.text('Perangkat pasangan'));
      await tester.pumpAndSettle();
      expect(find.text('BLE · -48 dBm'), findsOneWidget);
      expect(find.text('Wi-Fi Direct'), findsWidgets);

      await tester.tap(find.text('Redmi Note 12'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sambungkan'));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'connect');
      expect(calls.last.arguments, {'id': 'wifi:aa:bb'});

      sink.success({'type': 'connected'});
      await tester.pumpAndSettle();
      expect(find.text('Terhubung ke Redmi Note 12'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
