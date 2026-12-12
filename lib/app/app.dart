import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../presentation/features/feature_screens.dart';
import '../presentation/features/daily_screens.dart';

class BabySenseApp extends StatelessWidget {
  const BabySenseApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: 'BabySense AI',
        debugShowCheckedModeBanner: false,
        locale: const Locale('tr', 'TR'),
        supportedLocales: const [Locale('tr', 'TR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff237d77)),
          scaffoldBackgroundColor: const Color(0xfff6f9fc),
          useMaterial3: true,
          inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: Colors.white,
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
          appBarTheme: const AppBarTheme(
              backgroundColor: Color(0xfff6f9fc), centerTitle: false),
          filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 50),
                  padding: const EdgeInsets.symmetric(horizontal: 22))),
        ),
        routerConfig: _router,
      );
}

final _router = GoRouter(
  initialLocation: '/splash',
  routes: [
    GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
    GoRoute(path: '/onboarding', builder: (_, __) => const OnboardingScreen()),
    GoRoute(path: '/login', redirect: (_, __) => '/setup'),
    GoRoute(path: '/register', redirect: (_, __) => '/setup'),
    GoRoute(path: '/setup', builder: (_, __) => const ProfileSetupScreen()),
    ShellRoute(
      builder: (context, state, child) => AppShell(state: state, child: child),
      routes: [
        GoRoute(path: '/home', builder: (_, __) => const DailyHomeScreen()),
        GoRoute(path: '/diary', builder: (_, __) => const CareDiaryScreen()),
        GoRoute(path: '/monitoring', redirect: (_, __) => '/diary'),
        GoRoute(path: '/history', builder: (_, __) => const HistoryScreen()),
        GoRoute(path: '/notifications', redirect: (_, __) => '/history'),
        GoRoute(
            path: '/settings', builder: (_, __) => const LocalSettingsScreen()),
      ],
    ),
    GoRoute(
        path: '/audio-record', builder: (_, __) => const AudioRecordScreen()),
    GoRoute(
      path: '/live-monitoring/:sessionId',
      redirect: (_, __) => '/diary',
    ),
    GoRoute(
      path: '/prediction/:analysisId',
      builder: (_, state) =>
          PredictionScreen(analysisId: state.pathParameters['analysisId']!),
    ),
    GoRoute(
        path: '/baby-profile', builder: (_, __) => const ProfileSetupScreen()),
    GoRoute(path: '/premium', redirect: (_, __) => '/settings'),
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
      ('/diary', Icons.menu_book_outlined, 'Günlük'),
      ('/history', Icons.history, 'Geçmiş'),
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
