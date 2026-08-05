import '../entities/app_models.dart';
import '../repositories/app_repositories.dart';

class GetLaunchDestination {
  const GetLaunchDestination(this._preferences, this._auth);
  final AppPreferencesRepository _preferences;
  final AuthRepository _auth;

  Future<String> call() async {
    if (!await _preferences.hasCompletedOnboarding()) return '/onboarding';
    return await _auth.currentUser() == null ? '/login' : '/home';
  }
}

class CompleteOnboarding {
  const CompleteOnboarding(this._repository);
  final AppPreferencesRepository _repository;
  Future<void> call() => _repository.completeOnboarding();
}

class AnalyseCry {
  const AnalyseCry(this._repository);
  final AnalysisRepository _repository;
  Future<AnalysisRecord> call() => _repository.analyseRecording();
}

class StartMonitoring {
  const StartMonitoring(this._repository);
  final MonitoringRepository _repository;
  Future<MonitoringSession> call() => _repository.start();
}

class StopMonitoring {
  const StopMonitoring(this._repository);
  final MonitoringRepository _repository;
  Future<void> call(String sessionId) => _repository.stop(sessionId);
}

class SignIn {
  const SignIn(this._repository);
  final AuthRepository _repository;
  Future<AppUser> call(String email, String password) =>
      _repository.signIn(email, password);
}

class Register {
  const Register(this._repository);
  final AuthRepository _repository;
  Future<AppUser> call(String name, String email, String password) =>
      _repository.register(name, email, password);
}

class GetAnalysisHistory {
  const GetAnalysisHistory(this._repository);
  final HistoryRepository _repository;
  Future<List<AnalysisRecord>> call() => _repository.getHistory();
}

class GetBabyProfile {
  const GetBabyProfile(this._repository);
  final BabyProfileRepository _repository;
  Future<BabyProfile> call() => _repository.getProfile();
}

class SaveBabyProfile {
  const SaveBabyProfile(this._repository);
  final BabyProfileRepository _repository;
  Future<void> call(BabyProfile profile) => _repository.saveProfile(profile);
}

class MarkAllNotificationsRead {
  const MarkAllNotificationsRead(this._repository);
  final NotificationRepository _repository;
  Future<void> call() => _repository.markAllRead();
}

class UpdateSettings {
  const UpdateSettings(this._repository);
  final SettingsRepository _repository;
  Future<void> call(UserSettings settings) => _repository.save(settings);
}

class ActivateMockPremium {
  const ActivateMockPremium(this._repository);
  final PremiumRepository _repository;
  Future<Subscription> call() => _repository.activateMockPremium();
}

class GetAnalysisById {
  const GetAnalysisById(this._repository);
  final AnalysisRepository _repository;
  Future<AnalysisRecord?> call(String id) => _repository.getById(id);
}

class SubmitAnalysisFeedback {
  const SubmitAnalysisFeedback(this._repository);
  final AnalysisRepository _repository;
  Future<void> call(String id, bool helpful) =>
      _repository.submitFeedback(id, helpful);
}

class ObserveMonitoringSession {
  const ObserveMonitoringSession(this._repository);
  final MonitoringRepository _repository;
  Stream<MonitoringSession> call(String sessionId) => _repository.observe(sessionId);
}

class GetNotifications {
  const GetNotifications(this._repository);
  final NotificationRepository _repository;
  Future<List<AppNotification>> call() => _repository.getAll();
}

class GetSettings {
  const GetSettings(this._repository);
  final SettingsRepository _repository;
  Future<UserSettings> call() => _repository.get();
}

class GetSubscription {
  const GetSubscription(this._repository);
  final PremiumRepository _repository;
  Future<Subscription> call() => _repository.get();
}
