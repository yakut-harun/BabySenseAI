import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import 'app/app.dart';
import 'data/local/local_store.dart';
import 'services/audio_capture_service.dart';
import 'services/capture_audio_analysis_service.dart';
import 'services/log_mel_feature_extractor.dart';
import 'services/tflite_cry_classifier.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await LocalAppStore.open();

  LogMelFeatureExtractor? featureExtractor;
  TfliteCryClassifier? classifier;
  try {
    featureExtractor = await LogMelFeatureExtractor.load();
    classifier = await TfliteCryClassifier.tryLoad();
  } catch (_) {
    featureExtractor = null;
    classifier = null;
  }

  runApp(
    ProviderScope(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        captureAudioAnalysisServiceProvider.overrideWithValue(
          CaptureAudioAnalysisService(
            capture: AudioCaptureService(),
            featureExtractor: featureExtractor,
            classifier: classifier,
          ),
        ),
      ],
      child: const BabySenseApp(),
    ),
  );
}
