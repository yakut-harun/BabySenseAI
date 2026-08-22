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
    this.windowCount = 1,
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

  /// How many windows of the clip the classifier scores.
  ///
  /// Defaults to 1 — the most energetic window — because multi-window voting
  /// was measured and it made the model worse. On the baby-disjoint test split
  /// macro F1 falls from 0.471 to 0.405 with five windows, and every
  /// aggregation rule tried lands in the same place (see
  /// `ml/scripts/eval_window_voting.py`). The cause is in training, not in the
  /// voting: `ml/training/features.py` always crops the most energetic window,
  /// so the model has never seen a quieter one and is confidently wrong on it.
  ///
  /// The plumbing stays because the fix is a retrain with random-offset crops,
  /// after which raising this number is the whole change on the device side.
  final int windowCount;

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
          final windows = await featureExtractor.pcmToModelWindowsAsync(
            clip.pcmSamples,
            maxWindows: windowCount,
          );
          // Window 0 is the most energetic one, i.e. the single window that
          // used to be the whole decision.
          final primary = windows.first.toList();

          final cryGate = _cryGate;
          if (cryGate == null) {
            // Without the learned gate there is no way to tell which windows
            // hold the cry and which hold room noise, and averaging silence
            // into the vote would be worse than not voting at all.
            return classifier.classify(primary);
          }

          // The cry/not-cry decision stays on the primary window alone. Its
          // threshold was calibrated against exactly this tensor, so letting
          // any of five windows clear it would quietly make the gate more
          // permissive than the number it was measured at.
          final probability = cryGate.cryProbability(primary);
          if (!cryGate.isCry(probability)) {
            return _notCry(
              probability: probability,
              advice: const [
                'Bu kayıt bebek ağlaması gibi gelmedi.',
                'Ortam sesi baskın olabilir; telefonu bebeğe yaklaştırıp tekrar deneyin.',
              ],
            );
          }

          // The remaining windows only refine which need it is, and only when
          // the gate agrees they contain a cry — that is what keeps a pause
          // between two wails out of the average.
          final voting = <List<double>>[primary];
          for (final window in windows.skip(1)) {
            final flat = window.toList();
            if (cryGate.isCry(cryGate.cryProbability(flat))) {
              voting.add(flat);
            }
          }

          return classifier.classifyWindows(voting);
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
        featureSchemaVersion: _classifier?.featureSchemaVersion,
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
        featureSchemaVersion: _classifier?.featureSchemaVersion,
      );
}
