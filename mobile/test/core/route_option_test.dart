import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/core/models/models.dart';
import 'package:tel_iseng/core/theme/app_theme.dart';

RouteOption _option(List<String> reasons) => RouteOption.fromJson({
  'rank': 1,
  'destination': {'id': 'p1', 'name': 'Posko', 'type': 'posko'},
  'distance_m': 27400,
  'duration_s': 11160,
  'avoids_hazards': true,
  'reasons': reasons,
  'warnings': <String>[],
});

void main() {
  test('insights drop reasons that repeat the stats shown on the card', () {
    final option = _option([
      '186 menit bermotor, 27.4 km.',
      'Menghindari zona bahaya dan jalan tertutup yang dilaporkan.',
      'Ketinggian 320 m, 40 m lebih tinggi dari posisimu.',
      'Kapasitas 1000 orang.',
      'Kebutuhan posko: Indomie, Popok Bayi.',
      'Muat untuk 4 orang.',
    ]);

    expect(option.insights, [
      'Menghindari zona bahaya dan jalan tertutup yang dilaporkan.',
      'Ketinggian 320 m, 40 m lebih tinggi dari posisimu.',
      'Muat untuk 4 orang.',
    ]);
    expect(option.reasons, hasLength(6));
  });

  test('insights keep everything when nothing repeats the card', () {
    final option = _option(['Menghindari zona bahaya.']);

    expect(option.insights, ['Menghindari zona bahaya.']);
  });

  testWidgets('chips resolve to no checkmark from the app theme', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Column(
            children: [
              FilterChip(
                label: const Text('Air bersih'),
                selected: true,
                onSelected: (_) {},
              ),
              ChoiceChip(
                avatar: const Icon(Icons.directions_walk),
                label: const Text('Jalan kaki'),
                selected: true,
                onSelected: (_) {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final type in [FilterChip, ChoiceChip]) {
      final context = tester.element(find.byType(type));
      expect(ChipTheme.of(context).showCheckmark, isFalse);
    }
    expect(find.byIcon(Icons.directions_walk), findsOneWidget);
  });
}
