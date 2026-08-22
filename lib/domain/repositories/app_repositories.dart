import '../entities/app_models.dart';

abstract interface class AppPreferencesRepository {
  Future<bool> hasCompletedOnboarding();
  Future<void> completeOnboarding();
}

abstract interface class AuthRepository {
  Future<AppUser?> currentUser();
  Future<AppUser> signIn(String email, String password);
  Future<AppUser> signInWithKeycloak();
  Future<AppUser> register(String name, String email, String password);
  Future<void> signOut();
  Future<bool> get isBackendAuthEnabled;
}

abstract interface class BabyProfileRepository {
  Future<BabyProfile> getProfile();
  Future<void> saveProfile(BabyProfile profile);
}

abstract interface class AnalysisRepository {
  Future<AnalysisRecord> analyseRecording();
  Future<AnalysisRecord?> getById(String id);
  Future<void> submitFeedback(String id, bool helpful);
  bool? feedbackFor(String id);
}

abstract interface class HistoryRepository {
  Future<List<AnalysisRecord>> getHistory();
}

abstract interface class MonitoringRepository {
  Future<MonitoringSession?> currentSession();
  Future<MonitoringSession> start();
  Future<void> stop(String sessionId);
  Stream<MonitoringSession> observe(String sessionId);
}

abstract interface class NotificationRepository {
  Future<List<AppNotification>> getAll();
  Future<void> markAllRead();
}

abstract interface class SettingsRepository {
  Future<UserSettings> get();
  Future<void> save(UserSettings settings);
}

/// KVKK data-subject operations over everything the app stored locally.
abstract interface class PrivacyRepository {
  /// Deletes every local trace of the parent and the baby, encrypted or not.
  Future<void> eraseAllLocalData();

  /// Applies the configured retention window and reports how many analyses
  /// were deleted.
  Future<int> enforceRetention();
}

abstract interface class PremiumRepository {
  Future<Subscription> get();
  Future<Subscription> activateMockPremium();
}
