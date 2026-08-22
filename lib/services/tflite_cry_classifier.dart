import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import '../domain/cry_analysis.dart';

/// On-device cry classifier backed by a validated TFLite export.
final class TfliteCryClassifier {
  TfliteCryClassifier._({
    required Interpreter interpreter,
    required List<CryNeed> labels,
    required double abstentionThreshold,
    required double temperature,
    required this.modelVersion,
    required this.featureSchemaVersion,
  })  : _interpreter = interpreter,
        _labels = labels,
        _abstentionThreshold = abstentionThreshold,
        _temperature = temperature;

  final Interpreter _interpreter;
  final List<CryNeed> _labels;
  final double _abstentionThreshold;
  final double _temperature;
  final String modelVersion;
  final String featureSchemaVersion;

  static TfliteCryClassifier? _cached;

  static const _bundledModels = ['mobilenetv3_small_cry_v9'];

  static Future<TfliteCryClassifier?> tryLoad() async {
    if (_cached != null) return _cached;

    for (final modelName in _bundledModels) {
      try {
        final metadataRaw = await rootBundle
            .loadString('assets/models/${modelName}_metadata.json');
        final metadata = jsonDecode(metadataRaw) as Map<String, dynamic>;
        final status = metadata['deploymentStatus'] as String? ?? '';
        if (status != 'poc-only' && status != 'poc-research') {
          continue;
        }

        final interpreter =
            await Interpreter.fromAsset('assets/models/$modelName.tflite');
        final labels = (metadata['labels'] as List<dynamic>)
            .map((label) => CryNeed.values.byName(label as String))
            .toList(growable: false);

        _cached = TfliteCryClassifier._(
          interpreter: interpreter,
          labels: labels,
          abstentionThreshold:
              (metadata['abstentionThreshold'] as num).toDouble(),
          temperature: (metadata['temperature'] as num).toDouble(),
          modelVersion: modelName,
          featureSchemaVersion:
              metadata['featureSchemaVersion'] as String? ?? 'unknown',
        );
        return _cached;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  CryAnalysis classify(List<double> modelInputFlat) =>
      classifyWindows([modelInputFlat]);

  /// Averages the calibrated prediction over several windows of one clip.
  ///
  /// Ten seconds of audio contain roughly four windows the model can see, and
  /// a baby rarely cries the same way through all of them. Averaging the
  /// calibrated distributions rather than counting hard votes keeps a window
  /// that was merely undecided from carrying the same weight as one the model
  /// was sure about.
  ///
  /// Disagreement is treated as information, not noise: when a minority of the
  /// windows actually picked the winning need, the reported confidence drops a
  /// step. The average can clear the abstention threshold while the windows
  /// underneath it point in different directions, and telling a parent
  /// "yüksek güven" for that is the failure mode worth designing against.
  CryAnalysis classifyWindows(List<List<double>> windows) {
    assert(windows.isNotEmpty, 'at least one window is required');

    final vote = aggregateWindowVotes([
      for (final window in windows) _calibratedProbabilities(window),
    ]);

    if (vote.probability < _abstentionThreshold) {
      return CryAnalysis(
        need: CryNeed.uncertain,
        confidence: Confidence.low,
        probability: vote.probability,
        advice: const [
          'Model bu kayıt için yeterince emin değil.',
          'Bebeğinizi kontrol edin; endişe duyarsanız sağlık uzmanına başvurun.',
        ],
        createdAt: DateTime.now(),
        isDemo: false,
        modelVersion: modelVersion,
        featureSchemaVersion: featureSchemaVersion,
      );
    }

    final need = _labels[vote.bestIndex];
    var confidence = _confidenceFor(vote.probability);
    if (vote.isSplit) confidence = _oneStepLower(confidence);

    return CryAnalysis(
      need: need,
      confidence: confidence,
      probability: vote.probability,
      advice: [
        ..._adviceFor(need, vote.probability),
        if (vote.isSplit)
          'Kaydın farklı bölümleri farklı sonuç verdi; bu tahmini temkinli değerlendirin.',
      ],
      createdAt: DateTime.now(),
      isDemo: false,
      modelVersion: modelVersion,
      featureSchemaVersion: featureSchemaVersion,
    );
  }

  List<double> _calibratedProbabilities(List<double> modelInputFlat) {
    final input = modelInputFlat.reshape([1, 128, 256, 3]);
    final output = List.generate(1, (_) => List.filled(_labels.length, 0.0));
    _interpreter.run(input, output);

    final probabilities =
        output.first.map((value) => (value as num).toDouble()).toList();
    return _applyTemperature(probabilities, _temperature);
  }

  Confidence _oneStepLower(Confidence confidence) => switch (confidence) {
        Confidence.high => Confidence.medium,
        Confidence.medium => Confidence.low,
        Confidence.low => Confidence.low,
      };

  /// Matches ml/training/calibration.py:
  /// softmax(log(softmaxOutput) / temperature).
  ///
  /// The TFLite model already returns softmax probabilities, not raw logits.
  /// Applying softmax directly to probabilities flattens the confidence values
  /// (even when temperature is below one), which incorrectly caused valid
  /// predictions to fall below the abstention threshold.
  List<double> _applyTemperature(List<double> probabilities, double temperature) {
    if (temperature <= 0) return probabilities;
    const epsilon = 1e-7;
    final scaled = probabilities
        .map((value) => log(value.clamp(epsilon, 1.0)) / temperature)
        .toList();
    final maxValue = scaled.reduce(max);
    final expValues = scaled.map((value) => exp(value - maxValue)).toList();
    final sum = expValues.fold<double>(0, (left, right) => left + right);
    return expValues.map((value) => value / sum).toList();
  }

  Confidence _confidenceFor(double probability) {
    if (probability >= 0.75) return Confidence.high;
    if (probability >= 0.55) return Confidence.medium;
    return Confidence.low;
  }

  List<String> _adviceFor(CryNeed need, double probability) {
    final percent = (probability * 100).round();
    return switch (need) {
      CryNeed.hunger => [
        'Model açlık ihtimalini %$percent olarak değerlendirdi.',
        'Son yemekten bu yana geçen süreyi kontrol edin.',
        'Bu sonuç tıbbi teşhis değildir.',
      ],
      CryNeed.discomfort => [
        'Model rahatsızlık ihtimalini %$percent olarak değerlendirdi.',
        'Bez, gaz veya aşırı sıcak/soğuk gibi temel ihtiyaçları kontrol edin.',
        'Ağrı veya hastalık belirtisi olduğunu göstermez.',
      ],
      CryNeed.fussiness => [
        'Model huzursuzluk ihtimalini %$percent olarak değerlendirdi.',
        'Yorgunluk veya uyku ihtiyacı olabilir; sakinleştirici rutin deneyin.',
        'Sonuç kesin teşhis sunmaz.',
      ],
      CryNeed.uncertain => const [
        'Model bu kayıt için yeterince emin değil.',
      ],
      // Both decided by the cry gate before this classifier runs; it never
      // labels a clip as not-a-cry, nor as a cry with no need attached.
      CryNeed.notCry => const [
        'Bu kayıt bebek ağlaması gibi gelmedi.',
      ],
      CryNeed.cryDetected => const [
        'Bebek ağlaması algılandı.',
      ],
    };
  }
}

/// Outcome of averaging one clip's windows.
@immutable
final class WindowVote {
  const WindowVote({
    required this.mean,
    required this.bestIndex,
    required this.agreeingWindows,
    required this.windowCount,
  });

  /// Mean calibrated probability per class.
  final List<double> mean;

  /// Class with the highest mean probability.
  final int bestIndex;

  /// How many windows picked [bestIndex] on their own.
  final int agreeingWindows;
  final int windowCount;

  double get probability => mean[bestIndex];

  /// True when a minority of windows actually picked the winning class.
  ///
  /// The mean can clear the abstention threshold while the windows underneath
  /// it point in different directions; that is a weaker result than the number
  /// suggests, and the caller lowers the reported confidence for it.
  bool get isSplit => agreeingWindows * 2 < windowCount;
}

/// Averages per-window calibrated distributions into a single decision.
///
/// Kept separate from the interpreter so the aggregation rule can be tested
/// without a TFLite model on the machine running the tests.
WindowVote aggregateWindowVotes(List<List<double>> calibratedPerWindow) {
  assert(calibratedPerWindow.isNotEmpty, 'at least one window is required');
  final classCount = calibratedPerWindow.first.length;
  final mean = List<double>.filled(classCount, 0);
  final winners = <int>[];

  for (final window in calibratedPerWindow) {
    assert(window.length == classCount, 'windows must agree on class count');
    for (var index = 0; index < classCount; index++) {
      mean[index] += window[index] / calibratedPerWindow.length;
    }
    winners.add(_argMaxOf(window));
  }

  final bestIndex = _argMaxOf(mean);
  return WindowVote(
    mean: List<double>.unmodifiable(mean),
    bestIndex: bestIndex,
    agreeingWindows: winners.where((winner) => winner == bestIndex).length,
    windowCount: calibratedPerWindow.length,
  );
}

int _argMaxOf(List<double> values) {
  var bestIndex = 0;
  for (var index = 1; index < values.length; index++) {
    if (values[index] > values[bestIndex]) bestIndex = index;
  }
  return bestIndex;
}

extension _Reshape on List<double> {
  List<List<List<List<double>>>> reshape(List<int> shape) {
    assert(shape.length == 4);
    final output = List.generate(
      shape[0],
      (_) => List.generate(
        shape[1],
        (_) => List.generate(
          shape[2],
          (_) => List.filled(shape[3], 0.0),
        ),
      ),
    );

    var index = 0;
    for (var batch = 0; batch < shape[0]; batch++) {
      for (var row = 0; row < shape[1]; row++) {
        for (var col = 0; col < shape[2]; col++) {
          for (var channel = 0; channel < shape[3]; channel++) {
            output[batch][row][col][channel] = this[index++];
          }
        }
      }
    }
    return output;
  }
}
