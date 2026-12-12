import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/motion/motion.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
import 'package:tel_iseng/core/theme/app_theme.dart';
import 'package:tel_iseng/features/settings/presentation/settings_screen.dart';

import '../../support/fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    Motion.instance.reset();
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearAccessibilityFeaturesTestValue();
  });

  Future<LocalStore> openStore([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    return LocalStore.open();
  }

  test('animations default to on and scale durations', () {
    expect(Motion.instance.enabled, isTrue);
    expect(
      Motion.d(const Duration(milliseconds: 200)),
      const Duration(milliseconds: 200),
    );
    expect(Motion.instance.overlayStyle, isNull);
  });

  test('turning animations off persists and zeroes every duration', () async {
    final store = await openStore();
    Motion.instance.load(store);
    await Motion.instance.setEnabled(false);
    expect(Motion.instance.enabled, isFalse);
    expect(Motion.d(const Duration(milliseconds: 200)), Duration.zero);
    expect(Motion.instance.overlayStyle, AnimationStyle.noAnimation);
    expect(store.getBool(Motion.storageKey, true), isFalse);

    Motion.instance.reset();
    expect(Motion.instance.enabled, isTrue);
    Motion.instance.load(store);
    expect(Motion.instance.enabled, isFalse);
  });

  test('the system accessibility setting also disables animations', () {
    TestWidgetsFlutterBinding
        .instance
        .platformDispatcher
        .accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    expect(Motion.instance.preference, isTrue);
    expect(Motion.instance.enabled, isFalse);
    expect(Motion.d(const Duration(seconds: 1)), Duration.zero);
  });

  test('page transitions are instant when animations are off', () async {
    const builder = MotionPageTransitionsBuilder();
    expect(builder.transitionDuration, isNot(Duration.zero));
    await Motion.instance.setEnabled(false);
    expect(builder.transitionDuration, Duration.zero);
    expect(builder.reverseTransitionDuration, Duration.zero);
    expect(builder.delegatedTransition, isNull);
  });

  testWidgets('tabs cross-fade when animations are on', (tester) async {
    Widget stack(int index) => MaterialApp(
      home: FadeIndexedStack(
        index: index,
        children: const [Text('a'), Text('b')],
      ),
    );
    await tester.pumpWidget(stack(0));
    await tester.pumpWidget(stack(1));
    await tester.pump(const Duration(milliseconds: 40));
    final mid = tester.widget<FadeTransition>(
      find.descendant(
        of: find.byType(FadeIndexedStack),
        matching: find.byType(FadeTransition),
      ),
    );
    expect(mid.opacity.value, lessThan(1));
    expect(mid.opacity.value, greaterThan(0));
    await tester.pumpAndSettle();
    expect(find.text('b'), findsOneWidget);
  });

  testWidgets('tabs switch instantly when animations are off', (tester) async {
    await Motion.instance.setEnabled(false);
    Widget stack(int index) => MaterialApp(
      home: FadeIndexedStack(
        index: index,
        children: const [Text('a'), Text('b')],
      ),
    );
    await tester.pumpWidget(stack(0));
    await tester.pumpWidget(stack(1));
    final fade = tester.widget<FadeTransition>(
      find.descendant(
        of: find.byType(FadeIndexedStack),
        matching: find.byType(FadeTransition),
      ),
    );
    expect(fade.opacity.value, 1);
  });

  testWidgets('press feedback eases away when a press becomes a drag', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(child: Pressable(child: SizedBox(width: 80, height: 80))),
      ),
    );
    final paint = find.descendant(
      of: find.byType(Pressable),
      matching: find.byType(Transform),
    );
    double scale() => tester.widget<Transform>(paint).transform.entry(0, 0);
    expect(scale(), 1);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(Pressable)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    expect(scale(), lessThan(1));
    expect(scale(), greaterThan(0.95));
    await gesture.moveBy(const Offset(0, 26));
    await tester.pumpAndSettle();
    expect(scale(), 1);
    await gesture.up();
  });

  testWidgets(
    'Material buttons use press feedback and keep it off on request',
    (tester) async {
      var activations = 0;
      await tester.pumpWidget(
        ListenableBuilder(
          listenable: Motion.instance,
          builder: (context, child) => MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => activations++,
                  child: const Text('Continue'),
                ),
              ),
            ),
          ),
        ),
      );
      final paint = find
          .ancestor(of: find.text('Continue'), matching: find.byType(Transform))
          .first;
      double scale() => tester.widget<Transform>(paint).transform.entry(0, 0);
      final center = tester.getCenter(find.text('Continue'));
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 110));
      await tester.pump(const Duration(milliseconds: 45));
      expect(scale(), inExclusiveRange(0.96, 1));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(activations, 1);
      expect(scale(), 1);

      await Motion.instance.setEnabled(false);
      await tester.pumpAndSettle();
      final second = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 200));
      expect(scale(), 1);
      await second.up();
      expect(activations, 2);
    },
  );

  testWidgets('swipe feedback follows the drag and eases the return', (
    tester,
  ) async {
    Widget panel(double offset, bool dragging) => MaterialApp(
      home: Center(
        child: VerticalDragFeedback(
          offset: offset,
          dragging: dragging,
          child: const Text('Panel'),
        ),
      ),
    );
    final panelLabel = find.text('Panel');
    await tester.pumpWidget(panel(0, false));
    final start = tester.getCenter(panelLabel).dy;
    await tester.pumpWidget(panel(40, true));
    expect(tester.getCenter(panelLabel).dy, start + 40);

    await tester.pumpWidget(panel(0, false));
    await tester.pump(const Duration(milliseconds: 70));
    expect(
      tester.getCenter(panelLabel).dy,
      inExclusiveRange(start, start + 40),
    );
    await tester.pumpAndSettle();
    expect(tester.getCenter(panelLabel).dy, start);
  });

  testWidgets('the settings switch turns every animation off and on', (
    tester,
  ) async {
    AppData.instance = await seededAppData();
    Motion.instance.load(AppData.instance.store);
    await tester.pumpWidget(const MaterialApp(home: SettingsScreen()));
    await tester.pumpAndSettle();

    final title = find.text(AppStrings.settingsAnimationsTitle);
    await tester.scrollUntilVisible(title, 200);
    expect(find.text(AppStrings.settingsAnimationsOn), findsOneWidget);

    final toggle = find.descendant(
      of: find.ancestor(of: title, matching: find.byType(Row)).first,
      matching: find.byType(Switch),
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(Motion.instance.enabled, isFalse);
    expect(find.text(AppStrings.settingsAnimationsOff), findsOneWidget);
    expect(AppData.instance.store.getBool(Motion.storageKey, true), isFalse);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(Motion.instance.enabled, isTrue);
  });

  testWidgets('reveal fades its child in and renders it instantly when off', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Reveal(child: Text('card'))),
    );
    final opacity = tester.widget<Opacity>(find.byType(Opacity));
    expect(opacity.opacity, lessThan(1));
    await tester.pumpAndSettle();
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
    expect(find.text('card'), findsOneWidget);

    await Motion.instance.setEnabled(false);
    await tester.pumpWidget(
      const MaterialApp(
        home: Reveal(key: ValueKey('again'), child: Text('card')),
      ),
    );
    expect(find.byType(Opacity), findsNothing);
    expect(find.text('card'), findsOneWidget);
  });

  testWidgets('reveal with animate off shows its child at full opacity', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Reveal(animate: false, child: Text('card'))),
    );
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
    expect(find.text('card'), findsOneWidget);
  });

  group('map camera animation', () {
    Future<MapController> pumpMap(WidgetTester tester) async {
      final controller = MapController();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 300,
            height: 300,
            child: FlutterMap(
              mapController: controller,
              options: const MapOptions(
                initialCenter: LatLng(-7.6, 110.4),
                initialZoom: 10,
              ),
              children: const [],
            ),
          ),
        ),
      );
      await tester.pump();
      return controller;
    }

    testWidgets('fast zoom taps accumulate and dragging takes control', (
      tester,
    ) async {
      final controller = await pumpMap(tester);
      final animator = MapCameraAnimator(controller, tester);
      try {
        animator.zoomBy(1, min: 4, max: 18);
        animator.zoomBy(1, min: 4, max: 18);
        await tester.pumpAndSettle();
        expect(controller.camera.zoom, closeTo(12, 1e-6));

        const target = LatLng(-7.8, 110.6);
        animator.moveTo(target, 14);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        await tester.drag(find.byType(FlutterMap), const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(controller.camera.center, isNot(target));
        expect(controller.camera.zoom, lessThan(14));
      } finally {
        animator.dispose();
      }
    });

    testWidgets('glides to the target when animations are on', (tester) async {
      final controller = await pumpMap(tester);
      final animator = MapCameraAnimator(controller, tester);
      animator.moveTo(const LatLng(-7.8, 110.6), 12);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final mid = controller.camera;
      expect(mid.center.latitude, isNot(-7.6));
      expect(mid.center.latitude, isNot(-7.8));
      expect(mid.zoom, inExclusiveRange(10, 12));
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.camera.center.latitude, closeTo(-7.8, 1e-6));
      expect(controller.camera.zoom, closeTo(12, 1e-6));
      animator.dispose();
    });

    testWidgets('jumps straight to the target when animations are off', (
      tester,
    ) async {
      await Motion.instance.setEnabled(false);
      final controller = await pumpMap(tester);
      final animator = MapCameraAnimator(controller, tester);
      animator.moveTo(const LatLng(-7.8, 110.6), 12);
      expect(controller.camera.center.latitude, closeTo(-7.8, 1e-6));
      expect(controller.camera.zoom, closeTo(12, 1e-6));
      animator.dispose();
    });
  });
}
