import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tel_iseng/core/app_data.dart';
import 'package:tel_iseng/core/motion/motion.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/core/strings/app_strings.dart';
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

  testWidgets('pressable shrinks while held and snaps back', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(child: Pressable(child: SizedBox(width: 80, height: 80))),
      ),
    );
    double scale() =>
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    expect(scale(), 1);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(Pressable)),
    );
    await tester.pump();
    expect(scale(), lessThan(1));
    await gesture.up();
    await tester.pump();
    expect(scale(), 1);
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
}
