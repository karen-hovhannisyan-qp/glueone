import 'dart:async';

import 'package:flutter/material.dart';

import 'screens/glucose_screen.dart';
import 'screens/meals_screen.dart';
import 'screens/reports_screen.dart';
import 'screens/sensor_screen.dart';
import 'screens/today_screen.dart';
import 'widgets/common.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});

  static void goTo(BuildContext context, int index) => context.findAncestorStateOfType<_ShellState>()?.select(index);

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _index = 0;
  Timer? _clock;

  void select(int i) => setState(() => _index = i);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // "2 min ago" texts and the hero trace's time window move with the clock.
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // The native engine kept running while the UI was paused; pull what it collected.
    context.app.cgm.reload();
    unawaited(context.app.cloud.onResumed());
  }

  @override
  void dispose() {
    _clock?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [TodayScreen(), GlucoseScreen(), MealsScreen(), ReportsScreen(), SensorScreen()],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: select,
        destinations: [
          NavigationDestination(icon: const Icon(Icons.wb_twilight_outlined), selectedIcon: const Icon(Icons.wb_twilight), label: s.t('nav_today')),
          NavigationDestination(icon: const Icon(Icons.show_chart_outlined), selectedIcon: const Icon(Icons.show_chart), label: s.t('nav_glucose')),
          NavigationDestination(icon: const Icon(Icons.restaurant_outlined), selectedIcon: const Icon(Icons.restaurant), label: s.t('nav_meals')),
          NavigationDestination(icon: const Icon(Icons.description_outlined), selectedIcon: const Icon(Icons.description), label: s.t('nav_reports')),
          NavigationDestination(icon: const Icon(Icons.sensors_outlined), selectedIcon: const Icon(Icons.sensors), label: s.t('nav_sensor')),
        ],
      ),
    );
  }
}
