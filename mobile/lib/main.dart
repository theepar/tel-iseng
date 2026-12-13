import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/app_data.dart';
import 'features/evacuation/data/evac_tracker.dart';
import 'features/evacuation/data/nav_session.dart';
import 'core/strings/app_strings.dart';
import 'features/history/presentation/disaster_history_screen.dart';
import 'features/evacuation/presentation/evacuation_screen.dart';
import 'features/evacuation/presentation/evacuation_navigation_screen.dart';
import 'features/home/presentation/home_screen.dart';
import 'features/posko/presentation/posko_editor_screen.dart';
import 'features/posko/presentation/posko_forum_screen.dart';
import 'features/settings/presentation/settings_screen.dart';
import 'features/posko/presentation/posko_screen.dart';
import 'core/theme/app_theme.dart';
import 'shared/widgets/tel_iseng_bottom_nav.dart';
import 'shared/widgets/startup_gate.dart';
import 'core/motion/motion.dart';
import 'core/accessibility/accessibility.dart';

void main() {
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const TelIsengApp(initialize: _initialize));
}

Future<void> _initialize(Future<void> firstScreenVisible) async {
  await AppData.init(
    firstScreenVisible: firstScreenVisible,
    onStoreReady: (store) {
      Motion.instance.load(store);
      Accessibility.instance.load(store);
      EvacTracker.instance.attachStore(store);
    },
  );
  EvacTracker.instance.rerouter = (from, mode) =>
      AppData.instance.routes.advice(from, mode: mode, limit: 5);
  EvacTracker.instance.directRerouter = (from, trip) => AppData.instance.routes
      .routeTo(from, trip.destPoint, name: trip.destName, mode: trip.mode);
  await _setupEvacTracker();
}

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

Future<void> _setupEvacTracker() async {
  final tracker = EvacTracker.instance;
  tracker.onLaunch = _handleEvacLaunch;
  await tracker.init();
}

EvacLaunch? _pendingEvacLaunch;

void _handleEvacLaunch(EvacLaunch launch) {
  final navigator = appNavigatorKey.currentState;
  if (navigator == null) {
    _pendingEvacLaunch = launch;
    return;
  }
  switch (launch.action) {
    case 'open_trip':
      final tracker = EvacTracker.instance;
      final trip = tracker.trip;
      final option = tracker.route;
      if (EvacuationNavigationScreen.showing ||
          trip == null ||
          trip.arrived ||
          option == null ||
          trip.destId != launch.destId)
        return;
      navigator.push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(
            name: EvacuationNavigationScreen.routeName,
          ),
          builder: (_) => EvacuationNavigationScreen(
            route: NavRoute.fromOption(option, mode: trip.mode),
          ),
        ),
      );
    case 'open_forum':
      if (launch.forumId.isEmpty) return;
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PoskoForumScreen(forumId: launch.forumId, title: launch.destName),
        ),
      );
    case 'create_posko':
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => PoskoEditorScreen(initialPoint: launch.point),
        ),
      );
  }
}

class TelIsengApp extends StatelessWidget {
  const TelIsengApp({super.key, this.initialize});

  final Future<void> Function(Future<void> firstScreenVisible)? initialize;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Motion.instance, Accessibility.instance]),
      child: const AppShell(),
      builder: (context, shell) => MaterialApp(
        navigatorKey: appNavigatorKey,
        title: AppStrings.appName,
        debugShowCheckedModeBanner: false,
        theme: Accessibility.instance.theme(AppTheme.light),
        scrollBehavior: MotionScrollBehavior(animate: Motion.instance.enabled),
        builder: (context, child) {
          final navigator = MotionScope(
            child: Accessibility.instance.apply(context, child!),
          );
          return initialize == null
              ? navigator
              : StartupGate(initialize: initialize!, child: navigator);
        },
        themeAnimationDuration: Motion.d(const Duration(milliseconds: 160)),
        home: shell,
      ),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _currentIndex = 0;
  final Set<int> _opened = {0};
  Timer? _prewarm;

  void _select(int index) => setState(() {
    _currentIndex = index;
    _opened.add(index);
  });

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final launch = _pendingEvacLaunch;
      _pendingEvacLaunch = null;
      if (launch != null) _handleEvacLaunch(launch);
      _prewarm = Timer(const Duration(seconds: 4), _prewarmNext);
    });
  }

  void _prewarmNext() {
    if (!mounted) return;
    final next = [1, 2, 3].where((i) => !_opened.contains(i)).firstOrNull;
    if (next == null) return;
    setState(() => _opened.add(next));
    _prewarm = Timer(const Duration(milliseconds: 900), _prewarmNext);
  }

  @override
  void dispose() {
    _prewarm?.cancel();
    super.dispose();
  }

  Widget _tab(int index, Widget screen) => TickerMode(
    enabled: _currentIndex == index,
    child: _opened.contains(index) ? screen : const SizedBox.shrink(),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: false,
      body: FadeIndexedStack(
        index: _currentIndex,
        children: [
          _tab(0, const HomeScreen()),
          _tab(1, const EvacuationScreen()),
          _tab(2, const PoskoScreen()),
          _tab(3, const DisasterHistoryScreen()),
          _tab(4, const SettingsScreen(embedded: true)),
        ],
      ),
      bottomNavigationBar: TelIsengBottomNav(
        currentIndex: _currentIndex,
        onTabSelected: _select,
        onCenterPressed: () => _select(3),
        onSettingsPressed: () => _select(4),
      ),
    );
  }
}
