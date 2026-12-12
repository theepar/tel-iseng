import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/core/motion/motion.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/shared/widgets/map_compass.dart';

void main() {
  testWidgets('compass follows the phone and locks north on request', (
    tester,
  ) async {
    const channel = MethodChannel('tel_iseng/map_heading');
    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    addTearDown(Motion.instance.reset);

    Future<void> heading(double value) async {
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeSuccessEnvelope(value),
        (_) {},
      );
      await tester.pump();
    }

    final controller = MapController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              FlutterMap(
                mapController: controller,
                options: const MapOptions(
                  initialCenter: LatLng(-7.6, 110.4),
                  interactionOptions: MapCompass.interactions,
                ),
                children: const [],
              ),
              Positioned(
                top: 8,
                right: 8,
                child: MapCompass(mapController: controller),
              ),
            ],
          ),
        ),
      ),
    );

    expect(controller.camera.rotation, 0);
    final north = find.text('U');
    final east = find.text('T');
    final arrow = find.byIcon(Icons.navigation_rounded);
    final northUp = tester.getCenter(north);
    final arrowCenter = tester.getCenter(arrow);
    expect(methods, isEmpty);
    expect(find.byType(PopupMenuButton), findsNothing);
    await tester.tap(find.byType(MapCompass));
    await tester.pumpAndSettle();
    expect(methods, ['listen']);

    await heading(90);
    await tester.pump(const Duration(milliseconds: 160));
    expect(controller.camera.rotation, inExclusiveRange(270, 360));
    expect(
      tester.getCenter(north).dy,
      inExclusiveRange(northUp.dy, arrowCenter.dy),
    );
    expect(tester.getCenter(arrow), arrowCenter);
    await tester.pumpAndSettle();
    expect(controller.camera.rotation % 360, 270);
    expect(controller.camera.center, const LatLng(-7.6, 110.4));
    expect(tester.getCenter(north).dx, lessThan(arrowCenter.dx));
    expect((tester.getCenter(east) - northUp).distance, lessThan(0.001));
    expect(tester.getCenter(arrow), arrowCenter);
    expect(
      find.ancestor(
        of: arrow,
        matching: find.byWidgetPredicate(
          (widget) => widget is Transform && widget.transform.entry(0, 1) != 0,
        ),
      ),
      findsNothing,
    );

    expect(
      find.bySemanticsLabel('${AppStrings.mapFollowHeading} · 90°'),
      findsOneWidget,
    );
    await tester.tap(find.byType(MapCompass));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(controller.camera.rotation, inExclusiveRange(270, 360));
    await tester.pumpAndSettle();
    expect(controller.camera.rotation, 0);
    expect(tester.getCenter(north), northUp);
    expect(methods, ['listen', 'cancel']);

    await tester.tap(find.byType(MapCompass));
    await tester.pump();
    await heading(355);
    await tester.pumpAndSettle();
    expect(controller.camera.rotation, 5);
    await heading(5);
    await tester.pump(const Duration(milliseconds: 60));
    final angle = controller.camera.rotation;
    expect(angle, anyOf(lessThan(5), greaterThan(355)));
    await heading(80);
    expect(controller.camera.rotation, closeTo(angle, 0.001));
    await tester.pumpAndSettle();
    expect(controller.camera.rotation, 280);

    await Motion.instance.setEnabled(false);
    await heading(120);
    expect(controller.camera.rotation, 240);
    await tester.tap(find.byType(MapCompass));
    await tester.pump();
    expect(controller.camera.rotation, 0);
  });
}
