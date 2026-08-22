import 'package:flutter/foundation.dart';

import 'log_mel_feature_extractor.dart';
import 'tflite_cry_classifier.dart';
import 'tflite_cry_gate.dart';

/// Result of loading on-device ML assets after the first frame.
typedef MlBootstrapResult = ({
  LogMelFeatureExtractor? featureExtractor,
  TfliteCryClassifier? classifier,
  TfliteCryGate? cryGate,
  String? loadError,
});

/// Loads the feature extractor and TFLite models off the critical startup path.
Future<MlBootstrapResult> loadMlComponents() async {
  LogMelFeatureExtractor? featureExtractor;
  TfliteCryClassifier? classifier;
  TfliteCryGate? cryGate;
  String? loadError;

  try {
    featureExtractor = await LogMelFeatureExtractor.load();
  } catch (error, stackTrace) {
    loadError = 'Özellik çıkarıcı yüklenemedi: $error';
    debugPrint(loadError);
    debugPrintStack(stackTrace: stackTrace);
  }

  try {
    classifier = await TfliteCryClassifier.tryLoad();
    if (classifier == null && loadError == null) {
      loadError =
          'TFLite sınıflandırıcı bulunamadı veya deployment durumu uygun değil.';
    }
  } catch (error, stackTrace) {
    loadError = 'Model yüklenemedi: $error';
    debugPrint(loadError);
    debugPrintStack(stackTrace: stackTrace);
  }

  try {
    cryGate = await TfliteCryGate.tryLoad();
  } catch (error, stackTrace) {
    debugPrint('Cry gate could not be loaded: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
  if (cryGate == null) {
    // Not fatal, and deliberately not folded into loadError: the pitch-based
    // CryAcousticGate still rejects non-infant audio without any model, so the
    // app degrades to a weaker gate rather than to none.
    debugPrint('Cry gate unavailable; falling back to the acoustic gate alone.');
  }

  return (
    featureExtractor: featureExtractor,
    classifier: classifier,
    cryGate: cryGate,
    loadError: loadError,
  );
}
