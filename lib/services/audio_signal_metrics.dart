import 'dart:math';
import 'dart:typed_data';

/// Deterministic PCM measurements fed into [AudioQualityGate].
final class AudioSignalMetrics {
  const AudioSignalMetrics({
    required this.durationMilliseconds,
    required this.activityRatio,
    required this.clippingRatio,
  });

  final int durationMilliseconds;
  final double activityRatio;
  final double clippingRatio;

  static const int sampleRateHz = 16000;
  static const int frameSize = 400; // 25 ms at 16 kHz
  static const int hopSize = 160; // 10 ms at 16 kHz
  static const double activityRmsThreshold = 500;
  static const int clipThreshold = 32000;

  factory AudioSignalMetrics.fromPcm(
    Int16List samples, {
    int sampleRateHz = AudioSignalMetrics.sampleRateHz,
  }) {
    return AudioSignalMetrics(
      durationMilliseconds: (samples.length / sampleRateHz * 1000).round(),
      activityRatio: _activityRatio(samples),
      clippingRatio: _clippingRatio(samples),
    );
  }

  static double _clippingRatio(Int16List samples) {
    if (samples.isEmpty) return 0;
    var clipped = 0;
    for (final sample in samples) {
      if (sample.abs() >= clipThreshold) clipped++;
    }
    return clipped / samples.length;
  }

  static double _activityRatio(Int16List samples) {
    if (samples.length < frameSize) return 0;

    var activeFrames = 0;
    var totalFrames = 0;
    for (var offset = 0; offset + frameSize <= samples.length; offset += hopSize) {
      totalFrames++;
      var sumSquares = 0.0;
      for (var index = offset; index < offset + frameSize; index++) {
        final value = samples[index].toDouble();
        sumSquares += value * value;
      }
      final rms = sqrt(sumSquares / frameSize);
      if (rms >= activityRmsThreshold) activeFrames++;
    }
    return totalFrames == 0 ? 0 : activeFrames / totalFrames;
  }
}

Int16List pcmBytesToInt16List(Uint8List bytes) {
  final alignedLength = bytes.length - (bytes.length % 2);
  final samples = Int16List(alignedLength ~/ 2);
  for (var index = 0; index < samples.length; index++) {
    final byteIndex = index * 2;
    samples[index] = bytes[byteIndex] | (bytes[byteIndex + 1] << 8);
  }
  return samples;
}
