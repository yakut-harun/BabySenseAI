import 'package:flutter/foundation.dart';

import '../domain/cry_analysis.dart';
import 'audio_analysis_service.dart';
import 'audio_capture_service.dart';
import 'audio_quality_gate.dart';
import 'audio_signal_metrics.dart';
import 'cry_acoustic_gate.dart';
import 'log_mel_feature_extractor.dart';
import 'tflite_cry_classifier.dart';
import 'tflite_cry_gate.dart';

/// Records a real clip, decides whether it is an infant cry, and only then
/// predicts a care need.
///
/// The order matters. [TfliteCryClassifier] is a closed-set softmax over three
/// cry types: its probabilities sum to one for *any* audio, so on its own it
/// answers "hunger" to an adult talking and has no vocabulary for "that was not
/// a baby". Two independent gates run in front of it, and they are independent
/// on purpose — the learned gate's only non-cry training data is environmental
/// sound with no speech in it, while [CryAcousticGate] measures pitch and is
/// precisely what catches a human voice.
final class CaptureAudioAnalysisService implements AudioAnalysisService {
  CaptureAudioAnalysisService({
    required AudioCapturePort capture,
    AudioQualityGate qualityGate = const AudioQualityGate(),
    CryAcousticGate acousticGate = const CryAcousticGate(),
    LogMelFeatureExtractor? featureExtractor,
    TfliteCryClassifier? classifier,
    TfliteCryGate? cryGate,
    this.recordingDurationSeconds = 10,
  })  : _capture = capture,
        _qualityGate = qualityGate,
        _acousticGate = acousticGate,
        _featureExtractor = featureExtractor,
        _classifier = classifier,
        _cryGate = cryGate;

  final AudioCapturePort _capture;
  final AudioQualityGate _qualityGate;
  final CryAcousticGate _acousticGate;
  final LogMelFeatureExtractor? _featureExtractor;
  final TfliteCryClassifier? _classifier;
  final TfliteCryGate? _cryGate;
  final int recordingDurationSeconds;

  void Function(double progress)? onRecordingProgress;

  bool get isModelReady =>
      _featureExtractor != null && _classifier != null;

  String? get modelVersion => _classifier?.modelVersion;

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

      // Pitch check first: it needs no model, so a clip that is plainly an
      // adult voice never reaches the classifier even when the ML assets
      // failed to load.
      final acoustic = _acousticGate.evaluate(clip.pcmSamples);
      if (!acoustic.isInfantLike) {
        return _notCry(advice: acoustic.advice);
      }

      final classifier = _classifier;
      final featureExtractor = _featureExtractor;
      if (classifier != null && featureExtractor != null) {
        try {
          final modelInput =
              await featureExtractor.pcmToModelInputAsync(clip.pcmSamples);
          final flatInput = modelInput.toList();

          final cryGate = _cryGate;
          if (cryGate != null) {
            final probability = cryGate.cryProbability(flatInput);
            if (!cryGate.isCry(probability)) {
              return _notCry(
                probability: probability,
                advice: const [
                  'Bu kayıt bebek ağlaması gibi gelmedi.',
                  'Ortam sesi baskın olabilir; telefonu bebeğe yaklaştırıp tekrar deneyin.',
                ],
              );
            }
          }

          return classifier.classify(flatInput);
        } catch (error, stackTrace) {
          // A failure inside feature extraction or the interpreter must not
          // surface as a raw exception on a screen a parent is reading.
          debugPrint('On-device inference failed: $error');
          debugPrintStack(stackTrace: stackTrace);
          return _uncertain(
            advice: const [
              'Analiz bu kayıt için tamamlanamadı.',
              'Lütfen tekrar deneyin; sorun sürerse uygulamayı yeniden başlatın.',
              'Ağlama sürerse veya endişe duyarsanız sağlık uzmanına başvurun.',
            ],
          );
        }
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
        modelVersion: _classifier?.modelVersion,
      );

  /// Rejected as not an infant cry.
  ///
  /// [probability] is the gate's confidence that the clip *is* a cry, so a
  /// rejection carries a low number; it is recorded for telemetry rather than
  /// display, since showing it beside "not a cry" would read as a need score.
  CryAnalysis _notCry({
    required List<String> advice,
    double probability = 0,
  }) =>
      CryAnalysis(
        need: CryNeed.notCry,
        confidence: Confidence.low,
        probability: probability,
        advice: [
          ...advice,
          'Bebeğinizle ilgili endişeniz sürüyorsa sağlık uzmanına başvurun.',
        ],
        createdAt: DateTime.now(),
        isDemo: false,
        modelVersion: _cryGate?.modelVersion ?? _classifier?.modelVersion,
      );
}
