import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/app_data.dart';
import 'l10n/app_strings.dart';
import 'screens/disaster_history_screen.dart';
import 'screens/evacuation_screen.dart';
import 'screens/family_screen.dart';
import 'screens/home_screen.dart';
import 'screens/volunteer_screen.dart';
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
  runApp(const TelIsengApp());
}

class TelIsengApp extends StatelessWidget {
  const TelIsengApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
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
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: false,
      body: IndexedStack(
        index: _currentIndex,
        children: const [
          HomeScreen(),
          EvacuationScreen(),
          FamilyScreen(),
          VolunteerScreen(),
          DisasterHistoryScreen(),
        ],
      ),
      bottomNavigationBar: TelIsengBottomNav(
        currentIndex: _currentIndex,
        onTabSelected: (index) => setState(() => _currentIndex = index),
        onCenterPressed: () => setState(() => _currentIndex = 4),
      ),
    );
  }
}
