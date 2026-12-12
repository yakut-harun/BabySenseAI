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
///
/// [MlBootstrapResult.loadError] describes only failures a parent would notice:
/// the feature extractor and the cry gate. The need classifier is optional.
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
    cryGate = await TfliteCryGate.tryLoad();
    if (cryGate == null && loadError == null) {
      loadError = 'Ağlama tespit modeli bulunamadı veya yüklenemedi.';
    }
  } catch (error, stackTrace) {
    loadError = 'Ağlama tespit modeli yüklenemedi: $error';
    debugPrint(loadError);
    debugPrintStack(stackTrace: stackTrace);
  }

  try {
    // The shipped product uses the cry detector; do not allocate the disabled
    // care-need classifier's interpreter on every startup.
    classifier = null;
  } catch (error, stackTrace) {
    debugPrint('Need classifier could not be loaded: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
  if (classifier == null) {
    // Deliberately not folded into loadError. The care-need classifier is
    // disabled by default (docs/MODEL_CARD.md), so its absence changes nothing
    // a parent sees and must not be reported as a failure.
    debugPrint(
        'Need classifier unavailable; it is disabled by default anyway.');
  }

  return (
    featureExtractor: featureExtractor,
    classifier: classifier,
    cryGate: cryGate,
    loadError: loadError,
  );
}
