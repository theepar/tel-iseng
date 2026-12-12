import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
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
    Finder option(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate(
        (widget) => widget is CheckedPopupMenuItem,
      ),
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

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
    expect(methods, isEmpty);
    await tester.tap(find.byTooltip(AppStrings.mapNorthUp));
    await tester.pumpAndSettle();
    await tester.tap(option(AppStrings.mapFollowHeading));
    await tester.pumpAndSettle();
    expect(methods, ['listen']);

    await messenger.handlePlatformMessage(
      channel.name,
      codec.encodeSuccessEnvelope(90.0),
      (_) {},
    );
    await tester.pump();
    expect(controller.camera.rotation % 360, 270);
    expect(controller.camera.center, const LatLng(-7.6, 110.4));

    await tester.tap(find.byTooltip('${AppStrings.mapFollowHeading} · 90°'));
    await tester.pumpAndSettle();
    await tester.tap(option(AppStrings.mapNorthUp));
    await tester.pumpAndSettle();
    expect(controller.camera.rotation, 0);
    expect(methods, ['listen', 'cancel']);
  });
}
