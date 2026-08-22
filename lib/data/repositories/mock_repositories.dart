import 'dart:async';

import '../../domain/entities/app_models.dart';
import '../../domain/repositories/app_repositories.dart';
import '../../services/audio_analysis_service.dart';

class MockAppStore {
  bool onboardingComplete = false;
  AppUser? user;
  BabyProfile baby = BabyProfile(
    id: 'baby-1',
    name: 'Defne',
    birthDate: DateTime(2026, 4, 18),
    notes: 'Akşam rutininde beyaz gürültü sakinleştiriyor.',
  );
  UserSettings settings = const UserSettings();
  Subscription subscription = const Subscription();
  MonitoringSession? session;
  final records = <AnalysisRecord>[];
  final notifications = <AppNotification>[
    AppNotification(
      id: 'notification-1',
      title: 'İzleme hazır',
      body: 'Defne için canlı izlemeyi dilediğiniz zaman başlatabilirsiniz.',
      createdAt: DateTime.now().subtract(const Duration(minutes: 18)),
    ),
  ];
}

class MockAppPreferencesRepository implements AppPreferencesRepository {
  MockAppPreferencesRepository(this._store);
  final MockAppStore _store;
  @override
  Future<bool> hasCompletedOnboarding() async => _store.onboardingComplete;
  @override
  Future<void> completeOnboarding() async => _store.onboardingComplete = true;
}

class MockAuthRepository implements AuthRepository {
  MockAuthRepository(this._store);
  final MockAppStore _store;
  @override
  Future<AppUser?> currentUser() async => _store.user;
  @override
  Future<AppUser> signIn(String email, String password) async {
    await Future<void>.delayed(const Duration(milliseconds: 450));
    return _store.user = AppUser(id: 'parent-1', name: 'Harun', email: email);
  }

  @override
  Future<AppUser> register(String name, String email, String password) async {
    await Future<void>.delayed(const Duration(milliseconds: 450));
    return _store.user = AppUser(id: 'parent-1', name: name, email: email);
  }

  @override
  Future<AppUser> signInWithKeycloak() async => signIn('demo@babysense.ai', 'demo');

  @override
  Future<bool> get isBackendAuthEnabled async => false;

  @override
  Future<void> signOut() async => _store.user = null;
}

class MockBabyProfileRepository implements BabyProfileRepository {
  MockBabyProfileRepository(this._store);
  final MockAppStore _store;
  @override
  Future<BabyProfile> getProfile() async => _store.baby;
  @override
  Future<void> saveProfile(BabyProfile profile) async => _store.baby = profile;
}

class MockAnalysisRepository implements AnalysisRepository, HistoryRepository {
  MockAnalysisRepository(this._store, this._service);
  final MockAppStore _store;
  final AudioAnalysisService _service;

  @override
  Future<AnalysisRecord> analyseRecording() async {
    final record = AnalysisRecord(
      id: 'analysis-${DateTime.now().millisecondsSinceEpoch}',
      analysis: await _service.analyse(),
    );
    _store.records.insert(0, record);
    return record;
  }

  @override
  Future<AnalysisRecord?> getById(String id) async {
    for (final record in _store.records) {
      if (record.id == id) return record;
    }
    return null;
  }

  @override
  Future<List<AnalysisRecord>> getHistory() async =>
      List<AnalysisRecord>.unmodifiable(_store.records);

  @override
  Future<void> submitFeedback(String id, bool helpful) async {}

  @override
  bool? feedbackFor(String id) => null;
}

class MockMonitoringRepository implements MonitoringRepository {
  MockMonitoringRepository(this._store);
  final MockAppStore _store;
  @override
  Future<MonitoringSession?> currentSession() async => _store.session;
  @override
  Future<MonitoringSession> start() async =>
      _store.session = MonitoringSession(
        id: 'session-${DateTime.now().millisecondsSinceEpoch}',
        startedAt: DateTime.now(),
      );
  @override
  Future<void> stop(String sessionId) async => _store.session = null;
  @override
  Stream<MonitoringSession> observe(String sessionId) =>
      Stream.periodic(const Duration(seconds: 2), (count) {
        final current = _store.session;
        return MonitoringSession(
          id: sessionId,
          startedAt: current?.startedAt ?? DateTime.now(),
          environmentLevel: 24 + (count % 4) * 9,
        );
      });
}

class MockNotificationRepository implements NotificationRepository {
  MockNotificationRepository(this._store);
  final MockAppStore _store;
  @override
  Future<List<AppNotification>> getAll() async =>
      List<AppNotification>.unmodifiable(_store.notifications);
  @override
  Future<void> markAllRead() async {
    for (var index = 0; index < _store.notifications.length; index++) {
      _store.notifications[index] = _store.notifications[index].markRead();
    }
  }
}

class MockSettingsRepository implements SettingsRepository {
  MockSettingsRepository(this._store);
  final MockAppStore _store;
  @override
  Future<UserSettings> get() async => _store.settings;
  @override
  Future<void> save(UserSettings settings) async => _store.settings = settings;
}

class MockPremiumRepository implements PremiumRepository {
  MockPremiumRepository(this._store);
  final MockAppStore _store;
  @override
  Future<Subscription> get() async => _store.subscription;
  @override
  Future<Subscription> activateMockPremium() async =>
      _store.subscription = const Subscription(
        isPremium: true,
        planName: 'Premium Demo',
      );
}
