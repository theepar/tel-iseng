import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'l10n/app_strings.dart';
import 'screens/home_screen.dart';
import 'screens/placeholder_tab_screen.dart';
import 'theme/app_theme.dart';
import 'widgets/sos_sheet.dart';
import 'widgets/tel_iseng_bottom_nav.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );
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

  void _openSosSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const SosSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: false,
      body: IndexedStack(
        index: _currentIndex,
        children: const [
          HomeScreen(),
          PlaceholderTabScreen(
            icon: Icons.map_outlined,
            title: AppStrings.evacuationTitle,
            subtitle: AppStrings.evacuationSubtitle,
          ),
          PlaceholderTabScreen(
            icon: Icons.people_outline,
            title: AppStrings.familyTitle,
            subtitle: AppStrings.familySubtitle,
          ),
          PlaceholderTabScreen(
            icon: Icons.verified_user_outlined,
            title: AppStrings.volunteerTitle,
            subtitle: AppStrings.volunteerSubtitle,
          ),
        ],
      ),
      bottomNavigationBar: TelIsengBottomNav(
        currentIndex: _currentIndex,
        onTabSelected: (index) => setState(() => _currentIndex = index),
        onSosPressed: _openSosSheet,
      ),
    );
  }
}
