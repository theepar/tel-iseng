import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/app_data.dart';
import 'data/services/evac_tracker.dart';
import 'l10n/app_strings.dart';
import 'screens/disaster_history_screen.dart';
import 'screens/evacuation_screen.dart';
import 'screens/home_screen.dart';
import 'screens/posko_editor_screen.dart';
import 'screens/posko_forum_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/posko_screen.dart';
import 'theme/app_theme.dart';
import 'widgets/tel_iseng_bottom_nav.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );
  await AppData.init();
  await _setupEvacTracker();
  runApp(const TelIsengApp());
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
  const TelIsengApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      title: AppStrings.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: const AppShell(),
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
      body: IndexedStack(
        index: _currentIndex,
        children: const [
          HomeScreen(),
          EvacuationScreen(),
          PoskoScreen(),
          DisasterHistoryScreen(),
        ],
      ),
      bottomNavigationBar: TelIsengBottomNav(
        currentIndex: _currentIndex,
        onTabSelected: (index) => setState(() => _currentIndex = index),
        onCenterPressed: () => setState(() => _currentIndex = 3),
        onSettingsPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
      ),
    );
  }
}
