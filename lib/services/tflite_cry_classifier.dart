import 'dart:convert';
import 'dart:math';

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
    required String modelVersion,
  })  : _interpreter = interpreter,
        _labels = labels,
        _abstentionThreshold = abstentionThreshold,
        _temperature = temperature,
        modelVersion = modelVersion;

  final Interpreter _interpreter;
  final List<CryNeed> _labels;
  final double _abstentionThreshold;
  final double _temperature;
  final String modelVersion;

  static TfliteCryClassifier? _cached;

  static const _bundledModels = [
    'mobilenetv3_small_cry_v5',
    'mobilenetv3_small_cry_v4',
    'mobilenetv3_small_cry_v2',
  ];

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
        );
        return _cached;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  CryAnalysis classify(List<double> modelInputFlat) {
    final input = modelInputFlat.reshape([1, 128, 256, 3]);
    final output = List.generate(1, (_) => List.filled(_labels.length, 0.0));
    _interpreter.run(input, output);

    final logits =
        output.first.map((value) => (value as num).toDouble()).toList();
    final calibrated = _applyTemperature(logits, _temperature);
    final bestIndex = _argMax(calibrated);
    final bestProbability = calibrated[bestIndex];

    if (bestProbability < _abstentionThreshold) {
      return CryAnalysis(
        need: CryNeed.uncertain,
        confidence: Confidence.low,
        probability: bestProbability,
        advice: const [
          'Model bu kayıt için yeterince emin değil.',
          'Bebeğinizi kontrol edin; endişe duyarsanız sağlık uzmanına başvurun.',
        ],
        createdAt: DateTime.now(),
        isDemo: false,
      );
    }

    return CryAnalysis(
      need: _labels[bestIndex],
      confidence: _confidenceFor(bestProbability),
      probability: bestProbability,
      advice: _adviceFor(_labels[bestIndex], bestProbability),
      createdAt: DateTime.now(),
      isDemo: false,
    );
  }

  List<double> _applyTemperature(List<double> probabilities, double temperature) {
    if (temperature <= 0) return probabilities;
    final scaled = probabilities.map((value) => value / temperature).toList();
    final maxValue = scaled.reduce(max);
    final expValues = scaled.map((value) => exp(value - maxValue)).toList();
    final sum = expValues.fold<double>(0, (left, right) => left + right);
    return expValues.map((value) => value / sum).toList();
  }

  int _argMax(List<double> values) {
    var bestIndex = 0;
    for (var index = 1; index < values.length; index++) {
      if (values[index] > values[bestIndex]) bestIndex = index;
    }
    return bestIndex;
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
    };
  }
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
