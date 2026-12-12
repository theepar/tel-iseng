import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/app_data.dart';
import 'features/evacuation/data/evac_tracker.dart';
import 'core/strings/app_strings.dart';
import 'features/history/presentation/disaster_history_screen.dart';
import 'features/evacuation/presentation/evacuation_screen.dart';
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
  await AppData.init(firstScreenVisible: firstScreenVisible);
  Motion.instance.load(AppData.instance.store);
  Accessibility.instance.load(AppData.instance.store);
  await _setupEvacTracker();
}

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

Future<void> _setupEvacTracker() async {
  final tracker = EvacTracker.instance;
  tracker.rerouter = (from, mode) {
    final data = AppData.instance;
    return data.routes.advice(from, mode: mode, limit: 5);
  };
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
        builder: (context, child) {
          final navigator = Accessibility.instance.apply(context, child!);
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
  bool _settingsOpened = false;

  void _select(int index) => setState(() {
    _currentIndex = index;
    if (index == 4) _settingsOpened = true;
  });

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final launch = _pendingEvacLaunch;
      _pendingEvacLaunch = null;
      if (launch != null) _handleEvacLaunch(launch);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: false,
      body: FadeIndexedStack(
        index: _currentIndex,
        children: [
          TickerMode(enabled: _currentIndex == 0, child: const HomeScreen()),
          TickerMode(
            enabled: _currentIndex == 1,
            child: const EvacuationScreen(),
          ),
          TickerMode(enabled: _currentIndex == 2, child: const PoskoScreen()),
          TickerMode(
            enabled: _currentIndex == 3,
            child: const DisasterHistoryScreen(),
          ),
          TickerMode(
            enabled: _currentIndex == 4,
            child: _settingsOpened
                ? const SettingsScreen(embedded: true)
                : const SizedBox.shrink(),
          ),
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
