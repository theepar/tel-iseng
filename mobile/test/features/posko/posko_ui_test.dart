import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/posko/presentation/forum_members_sheet.dart';
import 'package:tel_iseng/features/posko/presentation/posko_editor_screen.dart';
import 'package:tel_iseng/features/posko/presentation/posko_forum_screen.dart';
import 'package:tel_iseng/features/posko/presentation/posko_map_layer.dart';
import 'package:tel_iseng/features/evacuation/presentation/route_advice_sheet.dart';

import '../../support/fixtures.dart';

void main() {
  setUp(() async {
    AppData.instance = await seededAppData();
  });

  testWidgets('forum screen shows a retry when the backend is unreachable', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PoskoForumScreen(
          forumId: 'x:1',
          title: 'Posko Uji',
          subtitle: 'Jl. Uji',
          needs: 'air, selimut',
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Posko Uji'), findsOneWidget);
    expect(find.text(AppStrings.forumPublicNote), findsOneWidget);
    expect(find.text('selimut'), findsOneWidget);
    expect(find.text(AppStrings.forumLoadFailed), findsOneWidget);
    expect(find.text(AppStrings.forumRetry), findsOneWidget);
  });

  testWidgets('posko map marker opens a card for open poskos only', (
    tester,
  ) async {
    PoskoForum? picked;
    PoskoForum forum(String id, String status) => PoskoForum.fromJson({
      'id': id,
      'name': 'Posko $id',
      'lat': -7.6,
      'lng': 110.4,
      'status': status,
      'needs': '- Indomie\n- Popok',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlutterMap(
            options: const MapOptions(
              initialCenter: LatLng(-7.6, 110.4),
              initialZoom: 12,
            ),
            children: [
              PoskoMapLayer(
                forums: [forum('A', 'open'), forum('B', 'closed')],
                onSelect: (f) => picked = f,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.home_work), findsOneWidget);
    await tester.tap(find.byIcon(Icons.home_work));
    expect(picked?.name, 'Posko A');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PoskoPeekCard(forum: picked!, distanceKm: 2, onOpen: () {}),
        ),
      ),
    );
    expect(find.text('Posko A'), findsOneWidget);
    expect(find.textContaining('Indomie, Popok'), findsOneWidget);
    expect(find.text(AppStrings.poskoOpenForum), findsOneWidget);
  });

  testWidgets('chat bubbles fit short text and name both sides', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ForumBubble(
                name: 'Budi',
                tag: 'AB12',
                text: 'ok',
                status: '10:00',
                mine: false,
              ),
              ForumBubble(
                name: 'Sari',
                tag: 'CD34',
                text: 'ya',
                status: '10:01',
                mine: true,
              ),
              ForumBubble(
                name: 'Budi',
                tag: 'AB12',
                text: 'Kami butuh selimut, air bersih, obat-obatan dan makanan bayi untuk posko malam ini.',
                status: '10:02',
                mine: false,
              ),
            ],
          ),
        ),
      ),
    );

    double width(String text) => tester
        .getSize(
          find.ancestor(
            of: find.text(text),
            matching: find.byType(IntrinsicWidth),
          ),
        )
        .width;

    expect(find.text('Budi · AB12'), findsNWidgets(2));
    expect(find.text('Sari'), findsOneWidget);
    expect(width('ok'), lessThan(160));
    expect(width('ya'), lessThan(160));
    expect(width('10:02'), greaterThan(400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('chat bubble shows the quoted message and reacts to a tap', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ForumBubble(
            name: 'Sari',
            tag: 'CD34',
            text: 'siap',
            status: '10:01',
            mine: false,
            replyName: 'Budi',
            replyText: 'butuh selimut',
            onTap: () => taps++,
          ),
        ),
      ),
    );

    expect(find.text('Budi'), findsOneWidget);
    expect(find.text('butuh selimut'), findsOneWidget);
    await tester.tap(find.text('siap'));
    expect(taps, 1);
  });

  testWidgets('swiping a bubble right replies and the pin opens maps', (
    tester,
  ) async {
    var replies = 0;
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ForumBubble(
            name: 'Budi',
            tag: 'AB12',
            text: 'halo',
            status: '10:00',
            mine: false,
            onReply: () => replies++,
            onOpenMaps: () => opened++,
          ),
        ),
      ),
    );

    await tester.drag(find.text('halo'), const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(replies, 1);
    expect(find.text('halo'), findsOneWidget);
    await tester.tap(find.byTooltip(AppStrings.forumOpenMaps));
    expect(opened, 1);
  });

  testWidgets('a short swipe is enough to reply and the bubble barely moves', (
    tester,
  ) async {
    var replies = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ForumBubble(
            name: 'Budi',
            tag: 'AB12',
            text: 'halo',
            status: '10:00',
            mine: false,
            onReply: () => replies++,
          ),
        ),
      ),
    );
    final start = tester.getTopLeft(find.text('halo')).dx;

    // Too short: nothing happens and the bubble returns.
    await tester.drag(find.text('halo'), const Offset(20, 0));
    await tester.pumpAndSettle();
    expect(replies, 0);

    // Hold a short drag and check how far the bubble follows the finger.
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('halo')),
    );
    await gesture.moveBy(const Offset(120, 0));
    await tester.pump();
    final shifted = tester.getTopLeft(find.text('halo')).dx - start;
    expect(shifted, lessThanOrEqualTo(52.5));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(replies, 1);
    expect(tester.getTopLeft(find.text('halo')).dx, closeTo(start, 0.5));

    // A short swipe of about 60 px is enough.
    await tester.drag(find.text('halo'), const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(replies, 2);
  });

  testWidgets('member tile shows the distance and offers Google Maps', (
    tester,
  ) async {
    var opened = 0;
    ForumMember member(String name, [double? lat]) => ForumMember.fromJson({
      'name': name,
      'tag': 'AB12',
      'mine': false,
      'last_seen': 1797000000,
      'lat': lat,
      'lng': lat == null ? null : 110.44,
      'located_at': lat == null ? 0 : 1797000000,
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (final m in [member('Budi', -7.55), member('Sari')])
                ForumMemberTile(
                  member: m,
                  from: const LatLng(-7.60, 110.44),
                  onOpenMaps: () => opened++,
                ),
            ],
          ),
        ),
      ),
    );

    expect(find.textContaining('5.5 km'), findsOneWidget);
    expect(find.byTooltip(AppStrings.forumOpenMaps), findsOneWidget);
    await tester.tap(find.byTooltip(AppStrings.forumOpenMaps));
    expect(opened, 1);
  });

  testWidgets('forum screen shows closed banner', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PoskoForumScreen(
          forumId: 'x:1',
          title: 'Posko Uji',
          closed: true,
        ),
      ),
    );
    expect(find.text(AppStrings.forumClosedBanner), findsOneWidget);
    expect(find.text(AppStrings.forumHint), findsNothing);
  });

  testWidgets('editor requires a name before submitting', (tester) async {
    tester.view.physicalSize = const Size(800, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: PoskoEditorScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.editorSubmit));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.editorNameRequired), findsOneWidget);
  });

  testWidgets('editor explains coverage and keeps the draft', (tester) async {
    tester.view.physicalSize = const Size(800, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: PoskoEditorScreen(initialPoint: LatLng(0, 0))),
    );
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.errOutsideRegion), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Posko Uji');
    await tester.tap(find.text(AppStrings.editorShowCoverage));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.editorSubmit));
    await tester.pumpAndSettle();
    expect(find.text('Posko Uji'), findsOneWidget);
    expect(find.text(AppStrings.errOutsideRegion), findsNWidgets(2));
    expect(find.text(AppStrings.errGeneric), findsNothing);
  });

  testWidgets('route sheet shows profile controls', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRouteAdviceSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.routeSheetTitle), findsOneWidget);
    expect(find.text(AppStrings.routeProfileTitle), findsOneWidget);
    expect(find.text(AppStrings.needWater), findsOneWidget);
    expect(find.text(AppStrings.routeModeWalk), findsOneWidget);
  });

  testWidgets('renaming profile in forum disposes dialog cleanly', (
    tester,
  ) async {
    AppData.instance = await seededAppData();
    await tester.pumpWidget(
      const MaterialApp(
        home: PoskoForumScreen(
          forumId: 'magelang-sleman:posko-1',
          title: 'Posko Uji',
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Halo semua');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Raissa',
    );
    await tester.tap(find.text(AppStrings.forumRenameSave));
    await tester.pumpAndSettle();
    expect(AppData.instance.store.getString('profile.display_name'), 'Raissa');
  });

  testWidgets('renaming updates earlier and queued messages', (tester) async {
    final renames = <String>[];
    var me = '';
    AppData.instance = await seededAppData(
      client: MockClient((request) async {
        if (request.url.path == '/api/forums/name') {
          renames.add('${(jsonDecode(request.body) as Map)['display_name']}');
          return http.Response('', 204);
        }
        if (request.url.path.endsWith('/messages')) {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 1,
                  'name': 'Raisa',
                  'tag': me,
                  'text': 'halo',
                  'created_at': 1797000000,
                },
                {
                  'id': 2,
                  'name': 'Dep',
                  'tag': 'ZZZZ',
                  'text': 'siap',
                  'created_at': 1797000060,
                  'reply_to': {'id': 1, 'name': 'Raisa', 'text': 'halo'},
                },
              ],
              'more': false,
            }),
            200,
          );
        }
        return http.Response('{"items":[],"locations_hidden":true}', 200);
      }),
    );
    me = AppData.instance.identity.deviceId.substring(0, 4).toUpperCase();
    await AppData.instance.store.setString('profile.display_name', 'Raisa');
    await AppData.instance.store.setJson('forum.outbox', [
      {
        'forum_id': 'x:1',
        'client_id': 'queued-0001',
        'display_name': 'Raisa',
        'text': 'antre',
      },
    ]);
    await tester.pumpWidget(
      const MaterialApp(
        home: PoskoForumScreen(forumId: 'x:1', title: 'Posko Uji'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Raisa'), findsNWidgets(3));

    await tester.tap(find.text('halo').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.forumChangeName));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Raisa-123',
    );
    await tester.tap(find.text(AppStrings.forumRenameSave));
    await tester.pumpAndSettle();

    expect(find.text('Raisa'), findsNothing);
    expect(find.text('Raisa-123'), findsNWidgets(3));
    expect(renames, ['Raisa-123']);
    expect(AppData.instance.forums.outbox.single['display_name'], 'Raisa-123');
  });

  testWidgets('member tile shows the maps button when a location is recorded', (
    tester,
  ) async {
    var opened = 0;
    Widget tile(ForumMember m) => ForumMemberTile(
      member: m,
      from: const LatLng(-7.6, 110.4),
      onOpenMaps: () => opened++,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              tile(
                const ForumMember(
                  name: 'Ani',
                  tag: 'a1',
                  mine: false,
                  lastSeen: 1,
                  lat: -7.61,
                  lng: 110.41,
                  locatedAt: 1,
                ),
              ),
              tile(
                const ForumMember(
                  name: 'Budi',
                  tag: 'b2',
                  mine: false,
                  lastSeen: 1,
                ),
              ),
              tile(
                const ForumMember(
                  name: 'Aku',
                  tag: 'c3',
                  mine: true,
                  lastSeen: 1,
                  lat: -7.6,
                  lng: 110.4,
                  locatedAt: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.map_outlined), findsNWidgets(2));
    expect(find.byIcon(Icons.location_off_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.map_outlined).first);
    expect(opened, 1);
  });
}
