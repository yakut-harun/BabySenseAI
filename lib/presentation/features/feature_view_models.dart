import '../../domain/entities/app_models.dart';
import '../../domain/repositories/app_repositories.dart';
import '../../domain/usecases/app_usecases.dart';

class SplashViewModel {
  const SplashViewModel(this._getLaunchDestination);
  final GetLaunchDestination _getLaunchDestination;
  Future<String> load() => _getLaunchDestination();
}

class OnboardingViewModel {
  const OnboardingViewModel(this._completeOnboarding);
  final CompleteOnboarding _completeOnboarding;
  Future<void> complete() => _completeOnboarding();
}

/// Feature-specific ViewModel contracts. Riverpod providers in `app/providers`
/// expose observable state for the implemented interactive flows.
class HomeViewModel {
  const HomeViewModel(this.babies, this.notifications);
  final BabyProfileRepository babies;
  final NotificationRepository notifications;
  Future<BabyProfile> loadBaby() => babies.getProfile();
  Future<List<AppNotification>> loadNotifications() => notifications.getAll();
}

class HistoryViewModel {
  const HistoryViewModel(this.repository);
  final HistoryRepository repository;
  Future<List<AnalysisRecord>> load() => repository.getHistory();
}

class PredictionViewModel {
  const PredictionViewModel(this.repository);
  final AnalysisRepository repository;
  Future<AnalysisRecord?> load(String id) => repository.getById(id);
  Future<void> submitFeedback(String id, bool helpful) =>
      repository.submitFeedback(id, helpful);
}

class BabyProfileViewModel {
  const BabyProfileViewModel(this.repository);
  final BabyProfileRepository repository;
  Future<BabyProfile> load() => repository.getProfile();
  Future<void> save(BabyProfile profile) => repository.saveProfile(profile);
}

class NotificationsViewModel {
  const NotificationsViewModel(this.repository);
  final NotificationRepository repository;
  Future<List<AppNotification>> load() => repository.getAll();
  Future<void> markAllRead() => repository.markAllRead();
}

class SettingsViewModel {
  const SettingsViewModel(this.repository);
  final SettingsRepository repository;
  Future<UserSettings> load() => repository.get();
  Future<void> save(UserSettings settings) => repository.save(settings);
}

class PremiumViewModel {
  const PremiumViewModel(this.repository);
  final PremiumRepository repository;
  Future<Subscription> load() => repository.get();
  Future<Subscription> activate() => repository.activateMockPremium();
}

class LiveMonitoringViewModel {
  const LiveMonitoringViewModel(this.repository);
  final MonitoringRepository repository;
  Stream<MonitoringSession> observe(String sessionId) => repository.observe(sessionId);
}
