import 'package:uuid/uuid.dart';
import '../../core/config/app_config.dart';

import '../../domain/entities/app_models.dart';
import '../../domain/repositories/app_repositories.dart';
import '../../services/audio_analysis_service.dart';
import '../../services/sync_service.dart';
import '../local/local_store.dart';

class LocalAppPreferencesRepository implements AppPreferencesRepository {
  LocalAppPreferencesRepository(this._store);
  final LocalAppStore _store;

  @override
  Future<bool> hasCompletedOnboarding() async => _store.onboardingComplete;

  @override
  Future<void> completeOnboarding() async {
    await _store.setOnboardingComplete(true);
  }
}

class LocalAuthRepository implements AuthRepository {
  LocalAuthRepository(this._store);
  final LocalAppStore _store;

  @override
  Future<AppUser?> currentUser() async => _store.getUser();

  @override
  Future<AppUser> signIn(String email, String password) async {
    await Future<void>.delayed(const Duration(milliseconds: 450));
    final user = AppUser(id: 'parent-1', name: 'Harun', email: email);
    await _store.saveUser(user);
    return user;
  }

  @override
  Future<AppUser> register(String name, String email, String password) async {
    await Future<void>.delayed(const Duration(milliseconds: 450));
    final user = AppUser(id: 'parent-1', name: name, email: email);
    await _store.saveUser(user);
    return user;
  }

  @override
  Future<AppUser> signInWithKeycloak() async {
    throw UnsupportedError(
        'Keycloak girişi yalnızca backend etkinken kullanılabilir.');
  }

  @override
  Future<bool> get isBackendAuthEnabled async => false;

  @override
  Future<void> signOut() async => _store.saveUser(null);
}

class LocalBabyProfileRepository implements BabyProfileRepository {
  LocalBabyProfileRepository(this._store);
  final LocalAppStore _store;

  @override
  Future<BabyProfile> getProfile() async => _store.getBabyProfile();

  @override
  Future<void> saveProfile(BabyProfile profile) async {
    await _store.saveBabyProfile(profile);
  }
}

class LocalAnalysisRepository implements AnalysisRepository, HistoryRepository {
  LocalAnalysisRepository(this._store, this._service, [this._syncService]);
  final LocalAppStore _store;
  final AudioAnalysisService _service;
  final SyncService? _syncService;

  @override
  Future<AnalysisRecord> analyseRecording() async {
    final record = AnalysisRecord(
      id: const Uuid().v4(),
      analysis: await _service.analyse(),
    );
    final history = [record, ..._store.analysisHistory];
    await _store.saveAnalysisHistory(history);

    await _store.enforceRetention();
    if (AppConfig.useBackendAuth) {
      await _syncService?.addAndSync(record.id, record.analysis);
    }
    return record;
  }

  @override
  Future<AnalysisRecord?> getById(String id) async {
    for (final record in _store.analysisHistory) {
      if (record.id == id) return record;
    }
    return null;
  }

  @override
  Future<List<AnalysisRecord>> getHistory() async =>
      List<AnalysisRecord>.unmodifiable(_store.analysisHistory);

  @override
  Future<void> submitFeedback(String id, bool helpful) async {
    final feedback = Map<String, bool>.from(_store.analysisFeedback);
    feedback[id] = helpful;
    await _store.saveAnalysisFeedback(feedback);
  }

  @override
  bool? feedbackFor(String id) => _store.analysisFeedback[id];

  Future<void> deleteRecord(String id) async {
    await _store.saveAnalysisHistory(
        _store.analysisHistory.where((r) => r.id != id).toList());
    await _store.saveAnalysisFeedback({..._store.analysisFeedback}..remove(id));
    await _store
        .saveSyncQueue(_store.syncQueue.where((r) => r.id != id).toList());
  }
}

class LocalPrivacyRepository implements PrivacyRepository {
  LocalPrivacyRepository(this._store);
  final LocalAppStore _store;

  @override
  Future<void> eraseAllLocalData() => _store.eraseAllData();

  @override
  Future<int> enforceRetention() => _store.enforceRetention();
}

class LocalSettingsRepository implements SettingsRepository {
  LocalSettingsRepository(this._store);
  final LocalAppStore _store;

  @override
  Future<UserSettings> get() async => _store.settings;

  @override
  Future<void> save(UserSettings settings) async {
    await _store.saveSettings(settings);
  }
}
