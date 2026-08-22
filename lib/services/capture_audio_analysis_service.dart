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

/// Records a real clip and decides whether it is an infant cry.
///
/// Two independent gates make that decision, and they are independent on
/// purpose — the learned gate's only non-cry training data is environmental
/// sound with no speech in it, while [CryAcousticGate] measures pitch and is
/// precisely what catches a human voice. Together they are the part of this
/// product the data actually supports: 0.975 accuracy, 0.967 cry recall, 1.00
/// non-cry rejection.
///
/// It stops there. [TfliteCryClassifier] can still name a care need and is
/// wired in behind [needClassificationEnabled], but grouped cross-validation
/// puts it at macro F1 0.325 against a 0.907 majority-class baseline: it never
/// predicts fussiness and never gets discomfort right, and no abstention
/// threshold changes that (docs/MODEL_CARD.md). Telling a parent "hunger, 82%"
/// on that evidence is the one thing this pipeline must not do.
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
    this.needClassificationEnabled = false,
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

  /// Whether to name a care need once a cry has been detected.
  ///
  /// Off by default and deliberately not a user-facing setting: it exists so
  /// the classifier can be re-enabled the day a corpus supports it, and so the
  /// tests that cover that path still have something to drive.
  final bool needClassificationEnabled;

  void Function(double progress)? onRecordingProgress;

  /// Whether the app can answer at all, i.e. whether the cry gate loaded.
  bool get isModelReady => _featureExtractor != null && _cryGate != null;

  String? get modelVersion => _cryGate?.modelVersion ?? _classifier?.modelVersion;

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

      final featureExtractor = _featureExtractor;
      final cryGate = _cryGate;
      if (featureExtractor != null && cryGate != null) {
        try {
          final windows = await featureExtractor.pcmToModelWindowsAsync(
            clip.pcmSamples,
            maxWindows: windowCount,
          );
          // Window 0 is the most energetic one, i.e. the single window the
          // gate's threshold was calibrated against.
          final primary = windows.first.toList();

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

          final classifier = _classifier;
          if (!needClassificationEnabled || classifier == null) {
            return _cryDetected(probability);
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
          'Ağlama tespit modeli cihaza yüklenemedi; uygulamayı yeniden başlatmayı deneyin.',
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

  /// Accepted as an infant cry, with no claim about why.
  ///
  /// The advice lists the ordinary causes rather than picking one. That is not
  /// a hedge: the classifier that used to pick one performs at the
  /// majority-class baseline, so a list a parent can work through is strictly
  /// more useful than a guess dressed as a percentage.
  CryAnalysis _cryDetected(double probability) => CryAnalysis(
        need: CryNeed.cryDetected,
        confidence: _confidenceFor(probability),
        probability: probability,
        advice: const [
          'Bebeğinizin ağladığı algılandı.',
          'Bu sürüm ağlamanın nedenini belirlemez. Sırayla kontrol edin: '
              'açlık, bez, uyku ihtiyacı, gaz, fazla sıcak veya soğuk.',
          'Sakinleştirmek için ten tene temas, sallama veya beyaz gürültü '
              'deneyebilirsiniz.',
          'Ağlama sürerse veya endişe duyarsanız sağlık uzmanına başvurun.',
        ],
        createdAt: DateTime.now(),
        isDemo: false,
        modelVersion: _cryGate?.modelVersion,
        featureSchemaVersion: _classifier?.featureSchemaVersion,
      );

  Confidence _confidenceFor(double probability) {
    if (probability >= 0.85) return Confidence.high;
    if (probability >= 0.70) return Confidence.medium;
    return Confidence.low;
  }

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
