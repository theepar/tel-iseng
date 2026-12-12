import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/features/shelters/presentation/shelter_layer.dart';

Shelter _shelter(String id, String type) => Shelter.fromJson({
  'id': id,
  'name': 'Titik $id',
  'type': type,
  'lat': -7.6,
  'lng': 110.4,
  'active': true,
  'description': 'belum diverifikasi petugas',
});

void main() {
  testWidgets('shelters show only when zoomed in and never duplicate poskos', (
    tester,
  ) async {
    Future<void> pump(double zoom) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlutterMap(
            key: ValueKey(zoom),
            options: MapOptions(
              initialCenter: const LatLng(-7.6, 110.4),
              initialZoom: zoom,
            ),
            children: [
              ShelterLayer(
                shelters: [
                  _shelter('A', 'assembly_point'),
                  _shelter('B', 'posko'),
                ],
                onSelect: (_) {},
              ),
            ],
          ),
        ),
      ),
    );

    await pump(10);
    await tester.pump();
    expect(find.byIcon(Icons.groups), findsNothing);

    await pump(13);
    await tester.pump();
    expect(find.byIcon(Icons.groups), findsOneWidget);
  });

  testWidgets('shelter card warns about unverified points', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShelterPeekCard(
            shelter: _shelter('A', 'assembly_point'),
            distanceKm: 1.5,
            onDirections: () => opened = true,
          ),
        ),
      ),
    );

    expect(find.text(AppStrings.shelterUnverified), findsOneWidget);
    await tester.tap(find.text(AppStrings.shelterDirections));
    expect(opened, isTrue);
  });
}
