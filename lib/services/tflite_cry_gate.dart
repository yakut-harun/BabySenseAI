import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

/// Learned open-set gate: "is this clip an infant cry at all?"
///
/// The need classifier is a closed-set softmax over three cry types, so its
/// probabilities sum to one for any input whatsoever — silence, a television,
/// an adult talking. It has no way to say "none of these". This gate supplies
/// the missing answer and runs first.
///
/// It consumes the identical 128x256x3 log-Mel tensor as the need classifier,
/// so a clip is featurised once and scored twice.
final class TfliteCryGate {
  TfliteCryGate._({
    required Interpreter interpreter,
    required int cryIndex,
    required int classCount,
    required this.cryThreshold,
    required this.modelVersion,
    required this.featureSchemaVersion,
  })  : _interpreter = interpreter,
        _cryIndex = cryIndex,
        _classCount = classCount;

  final Interpreter _interpreter;
  final int _cryIndex;
  final int _classCount;
  final double cryThreshold;
  final String modelVersion;
  final String featureSchemaVersion;

  static TfliteCryGate? _cached;

  static const _modelName = 'cry_gate_v1';

  static Future<TfliteCryGate?> tryLoad() async {
    if (_cached != null) return _cached;

    try {
      final metadataRaw = await rootBundle
          .loadString('assets/models/${_modelName}_metadata.json');
      final metadata = jsonDecode(metadataRaw) as Map<String, dynamic>;

      final labels = (metadata['labels'] as List<dynamic>).cast<String>();
      final cryIndex = labels.indexOf('cry');
      if (cryIndex < 0) return null;

      final interpreter =
          await Interpreter.fromAsset('assets/models/$_modelName.tflite');

      _cached = TfliteCryGate._(
        interpreter: interpreter,
        cryIndex: cryIndex,
        classCount: labels.length,
        cryThreshold: (metadata['cryThreshold'] as num).toDouble(),
        modelVersion: metadata['modelVersion'] as String? ?? _modelName,
        featureSchemaVersion: metadata['featureSchemaVersion'] as String,
      );
      return _cached;
    } catch (_) {
      return null;
    }
  }

  /// Probability that [modelInputFlat] is an infant cry.
  double cryProbability(List<double> modelInputFlat) {
    if (modelInputFlat.length != 128 * 256 * 3 || modelInputFlat.any((v) => !v.isFinite)) {
      throw ArgumentError('Invalid cry detector input.');
    }
    final input = _reshape(modelInputFlat);
    final output = List.generate(1, (_) => List.filled(_classCount, 0.0));
    _interpreter.run(input, output);
    final probability = (output.first[_cryIndex] as num).toDouble();
    if (!probability.isFinite || probability < 0 || probability > 1) {
      throw StateError('Invalid cry detector output.');
    }
    return probability;
  }

  bool isCry(double probability) => probability >= cryThreshold;

  List<List<List<List<double>>>> _reshape(List<double> values) {
    const height = 128;
    const width = 256;
    const channels = 3;
    final output = List.generate(
      1,
      (_) => List.generate(
        height,
        (_) => List.generate(width, (_) => List.filled(channels, 0.0)),
      ),
    );

    var index = 0;
    for (var row = 0; row < height; row++) {
      for (var column = 0; column < width; column++) {
        for (var channel = 0; channel < channels; channel++) {
          output[0][row][column][channel] = values[index++];
        }
      }
    }
    return output;
  }
}
