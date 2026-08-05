import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../presentation/features/feature_screens.dart';

class BabySenseApp extends StatelessWidget {
  const BabySenseApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: 'BabySense AI',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff386A8C)),
          useMaterial3: true,
          inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
        ),
        routerConfig: _router,
      );
}

final _router = GoRouter(
  initialLocation: '/splash',
  routes: [
    GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
    GoRoute(path: '/onboarding', builder: (_, __) => const OnboardingScreen()),
    GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
    GoRoute(path: '/register', builder: (_, __) => const RegisterScreen()),
    ShellRoute(
      builder: (context, state, child) => AppShell(state: state, child: child),
      routes: [
        GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
        GoRoute(path: '/monitoring', builder: (_, __) => const MonitoringScreen()),
        GoRoute(path: '/history', builder: (_, __) => const HistoryScreen()),
        GoRoute(path: '/notifications', builder: (_, __) => const NotificationsScreen()),
        GoRoute(path: '/settings', builder: (_, __) => const SettingsScreen()),
      ],
    ),
    GoRoute(path: '/audio-record', builder: (_, __) => const AudioRecordScreen()),
    GoRoute(
      path: '/live-monitoring/:sessionId',
      builder: (_, state) => LiveMonitoringScreen(sessionId: state.pathParameters['sessionId']!),
    ),
    GoRoute(
      path: '/prediction/:analysisId',
      builder: (_, state) => PredictionScreen(analysisId: state.pathParameters['analysisId']!),
    ),
    GoRoute(path: '/baby-profile', builder: (_, __) => const BabyProfileScreen()),
    GoRoute(path: '/premium', builder: (_, __) => const PremiumScreen()),
  ],
);

class AppShell extends StatelessWidget {
  const AppShell({required this.state, required this.child, super.key});
  final GoRouterState state;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const destinations = [
      ('/home', Icons.home_outlined, 'Ana sayfa'),
      ('/monitoring', Icons.sensors_outlined, 'İzleme'),
      ('/history', Icons.history, 'Geçmiş'),
      ('/notifications', Icons.notifications_none, 'Bildirimler'),
      ('/settings', Icons.settings_outlined, 'Ayarlar'),
    ];
    final index = destinations.indexWhere((item) => state.uri.path == item.$1);
    return Scaffold(
      appBar: AppBar(
        title: const Text('BabySense AI'),
        actions: [
          IconButton(
            tooltip: 'Bebek profili',
            onPressed: () => context.push('/baby-profile'),
            icon: const Icon(Icons.child_care),
          ),
          IconButton(
            tooltip: 'Premium',
            onPressed: () => context.push('/premium'),
            icon: const Icon(Icons.workspace_premium_outlined),
          ),
        ],
      ),
      body: SafeArea(child: child),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index < 0 ? 0 : index,
        onDestinationSelected: (value) => context.go(destinations[value].$1),
        destinations: [
          for (final item in destinations)
            NavigationDestination(icon: Icon(item.$2), label: item.$3),
        ],
      ),
    );
  }
}
