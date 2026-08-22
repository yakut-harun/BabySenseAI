import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/local_store.dart';
import '../data/repositories/hybrid_auth_repository.dart';
import '../data/repositories/local_repositories.dart';
import '../data/repositories/mock_repositories.dart';
import '../services/analysis_runtime.dart';
import '../services/backend_auth_service.dart';
import '../services/babysense_api_client.dart';
import '../services/sync_service.dart';
import '../domain/entities/app_models.dart';
import '../domain/repositories/app_repositories.dart';
import '../domain/usecases/app_usecases.dart';
import '../services/audio_analysis_service.dart';
import '../services/audio_capture_service.dart';
import '../services/capture_audio_analysis_service.dart';

final localStoreProvider = Provider<LocalAppStore>((ref) {
  throw UnimplementedError('LocalAppStore must be overridden in main()');
});
final analysisRuntimeProvider = Provider<AnalysisRuntime>((ref) {
  throw UnimplementedError('AnalysisRuntime must be overridden in main()');
});
final mockStoreProvider = Provider((ref) => MockAppStore());
final audioCaptureServiceProvider = Provider((ref) => AudioCaptureService());
final captureAudioAnalysisServiceProvider =
    Provider<CaptureAudioAnalysisService>((ref) {
  return CaptureAudioAnalysisService(
    capture: ref.watch(audioCaptureServiceProvider),
  );
});

final preferencesRepositoryProvider = Provider<AppPreferencesRepository>(
  (ref) => LocalAppPreferencesRepository(ref.watch(localStoreProvider)),
);
final backendAuthServiceProvider = Provider((ref) => BackendAuthService());
final apiClientProvider = Provider(
  (ref) => BabysenseApiClient(authService: ref.watch(backendAuthServiceProvider)),
);
final syncServiceProvider = Provider(
  (ref) => SyncService(
    store: ref.watch(localStoreProvider),
    apiClient: ref.watch(apiClientProvider),
  ),
);
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => HybridAuthRepository(
    store: ref.watch(localStoreProvider),
    backendAuth: ref.watch(backendAuthServiceProvider),
  ),
);
final babyRepositoryProvider = Provider<BabyProfileRepository>(
  (ref) => LocalBabyProfileRepository(ref.watch(localStoreProvider)),
);
final analysisRepositoryProvider = Provider<LocalAnalysisRepository>(
  (ref) => LocalAnalysisRepository(
    ref.watch(localStoreProvider),
    ref.watch(captureAudioAnalysisServiceProvider),
    ref.watch(syncServiceProvider),
  ),
  dependencies: [captureAudioAnalysisServiceProvider],
);
final monitoringRepositoryProvider = Provider<MonitoringRepository>(
  (ref) => MockMonitoringRepository(ref.watch(mockStoreProvider)),
);
final notificationRepositoryProvider = Provider<NotificationRepository>(
  (ref) => MockNotificationRepository(ref.watch(mockStoreProvider)),
);
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => LocalSettingsRepository(ref.watch(localStoreProvider)),
);
final premiumRepositoryProvider = Provider<PremiumRepository>(
  (ref) => MockPremiumRepository(ref.watch(mockStoreProvider)),
);
final privacyRepositoryProvider = Provider<PrivacyRepository>(
  (ref) => LocalPrivacyRepository(ref.watch(localStoreProvider)),
);

final launchDestinationProvider = FutureProvider<String>((ref) {
  return GetLaunchDestination(
    ref.watch(preferencesRepositoryProvider),
    ref.watch(authRepositoryProvider),
  )();
});

final babyProfileProvider = FutureProvider<BabyProfile>((ref) =>
    ref.watch(babyRepositoryProvider).getProfile());
final historyProvider = FutureProvider<List<AnalysisRecord>>(
    (ref) => ref.watch(analysisRepositoryProvider).getHistory());
final notificationsProvider = FutureProvider<List<AppNotification>>(
    (ref) => ref.watch(notificationRepositoryProvider).getAll());
final settingsProvider =
    FutureProvider<UserSettings>((ref) => ref.watch(settingsRepositoryProvider).get());
final subscriptionProvider =
    FutureProvider<Subscription>((ref) => ref.watch(premiumRepositoryProvider).get());

class AuthViewModel extends StateNotifier<AsyncValue<void>> {
  AuthViewModel(this._repository) : super(const AsyncData(null));
  final AuthRepository _repository;
  Future<bool> signIn(String email, String password) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _repository.signIn(email, password);
    });
    return !state.hasError;
  }

  Future<bool> register(String name, String email, String password) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _repository.register(name, email, password);
    });
    return !state.hasError;
  }

  Future<bool> signInWithKeycloak() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _repository.signInWithKeycloak();
    });
    return !state.hasError;
  }
}

final authViewModelProvider =
    StateNotifierProvider<AuthViewModel, AsyncValue<void>>(
  (ref) => AuthViewModel(ref.watch(authRepositoryProvider)),
);

final backendAuthEnabledProvider = FutureProvider<bool>(
  (ref) => ref.watch(authRepositoryProvider).isBackendAuthEnabled,
);

enum AudioRecordPhase { idle, recording, analysing, error }

@immutable
class AudioRecordUiState {
  const AudioRecordUiState({
    this.phase = AudioRecordPhase.idle,
    this.recordingProgress = 0,
    this.errorMessage,
  });

  final AudioRecordPhase phase;
  final double recordingProgress;
  final String? errorMessage;

  bool get isBusy =>
      phase == AudioRecordPhase.recording || phase == AudioRecordPhase.analysing;
}

class AudioRecordViewModel extends StateNotifier<AudioRecordUiState> {
  AudioRecordViewModel(this._analyse, this._analysisService)
      : super(const AudioRecordUiState());

  final AnalyseCry _analyse;
  final CaptureAudioAnalysisService _analysisService;

  Future<AnalysisRecord?> startAnalysis() async {
    state = const AudioRecordUiState(
      phase: AudioRecordPhase.recording,
      recordingProgress: 0,
    );

    _analysisService.onRecordingProgress = (progress) {
      state = AudioRecordUiState(
        phase: AudioRecordPhase.recording,
        recordingProgress: progress,
      );
    };

    try {
      state = const AudioRecordUiState(
        phase: AudioRecordPhase.analysing,
        recordingProgress: 1,
      );
      final record = await _analyse();
      state = const AudioRecordUiState();
      return record;
    } catch (error) {
      state = AudioRecordUiState(
        phase: AudioRecordPhase.error,
        errorMessage: error.toString(),
      );
      return null;
    } finally {
      _analysisService.onRecordingProgress = null;
    }
  }
}

final audioRecordViewModelProvider =
    StateNotifierProvider<AudioRecordViewModel, AudioRecordUiState>(
  (ref) => AudioRecordViewModel(
    AnalyseCry(ref.watch(analysisRepositoryProvider)),
    ref.watch(captureAudioAnalysisServiceProvider),
  ),
  dependencies: [
    captureAudioAnalysisServiceProvider,
    analysisRepositoryProvider,
  ],
);

class MonitoringViewModel extends StateNotifier<AsyncValue<MonitoringSession?>> {
  MonitoringViewModel(this._repository) : super(const AsyncData(null));
  final MonitoringRepository _repository;
  Future<MonitoringSession?> start() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => _repository.start());
    return state.valueOrNull;
  }

  Future<void> stop(String id) async {
    await _repository.stop(id);
    state = const AsyncData(null);
  }
}

final monitoringViewModelProvider =
    StateNotifierProvider<MonitoringViewModel, AsyncValue<MonitoringSession?>>(
  (ref) => MonitoringViewModel(ref.watch(monitoringRepositoryProvider)),
);

/// Demo service kept for unit tests and offline development fallback.
final demoAudioAnalysisServiceProvider =
    Provider<AudioAnalysisService>((ref) => DemoAudioAnalysisService());

/// Retries pending backend sync when the app returns to the foreground.
class SyncLifecycleWrapper extends ConsumerStatefulWidget {
  const SyncLifecycleWrapper({required this.child, super.key});
  final Widget child;

  @override
  ConsumerState<SyncLifecycleWrapper> createState() =>
      _SyncLifecycleWrapperState();
}

class _SyncLifecycleWrapperState extends ConsumerState<SyncLifecycleWrapper>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(syncServiceProvider).syncPending());
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
