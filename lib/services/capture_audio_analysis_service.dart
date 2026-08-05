import '../domain/cry_analysis.dart';
import 'audio_analysis_service.dart';
import 'audio_capture_service.dart';
import 'audio_quality_gate.dart';
import 'audio_signal_metrics.dart';
import 'log_mel_feature_extractor.dart';
import 'tflite_cry_classifier.dart';

/// Records a real clip, runs the quality gate, and returns an honest result.
final class CaptureAudioAnalysisService implements AudioAnalysisService {
  CaptureAudioAnalysisService({
    required AudioCapturePort capture,
    AudioQualityGate qualityGate = const AudioQualityGate(),
    LogMelFeatureExtractor? featureExtractor,
    TfliteCryClassifier? classifier,
    this.recordingDurationSeconds = 10,
  })  : _capture = capture,
        _qualityGate = qualityGate,
        _featureExtractor = featureExtractor,
        _classifier = classifier;

  final AudioCapturePort _capture;
  final AudioQualityGate _qualityGate;
  final LogMelFeatureExtractor? _featureExtractor;
  final TfliteCryClassifier? _classifier;
  final int recordingDurationSeconds;

  void Function(double progress)? onRecordingProgress;

  @override
  Future<CryAnalysis> analyse() async {
    if (!await _capture.requestPermission()) {
      return _uncertain(
        advice: const [
          'Mikrofon izni olmadan analiz yapılamaz.',
          'Cihaz ayarlarından BabySense AI için mikrofon erişimini açın.',
        ],
      );
    }

    CapturedAudioClip? clip;
    try {
      clip = await _capture.record(
        durationSeconds: recordingDurationSeconds,
        onProgress: onRecordingProgress,
      );

      final metrics = AudioSignalMetrics.fromPcm(clip.pcmSamples);
      final quality = _qualityGate.evaluate(
        durationMilliseconds: metrics.durationMilliseconds,
        speechOrCryActivityRatio: metrics.activityRatio,
        clippingRatio: metrics.clippingRatio,
      );

      if (!quality.isAccepted) {
        return _uncertain(advice: [quality.message!]);
      }

      final classifier = _classifier;
      final featureExtractor = _featureExtractor;
      if (classifier != null && featureExtractor != null) {
        final modelInput = featureExtractor.pcmToModelInput(clip.pcmSamples);
        return classifier.classify(modelInput.toList());
      }

      return _uncertain(
        advice: const [
          'Kayıt kalitesi analiz için yeterli görünüyor.',
          'Sınıflandırma modeli henüz cihaza yüklenmedi; bir sonraki sürümde tahmin üretilecek.',
          'Ağlama sürerse veya endişe duyarsanız sağlık uzmanına başvurun.',
        ],
      );
    } on AudioCaptureException catch (error) {
      return _uncertain(advice: [error.message]);
    } finally {
      clip?.dispose();
    }
  }

  CryAnalysis _uncertain({required List<String> advice}) => CryAnalysis(
        need: CryNeed.uncertain,
        confidence: Confidence.low,
        probability: 0,
        advice: advice,
        createdAt: DateTime.now(),
        isDemo: false,
      );
}
