import 'dart:math';
import 'dart:typed_data';

/// Deterministic PCM measurements fed into [AudioQualityGate].
final class AudioSignalMetrics {
  const AudioSignalMetrics({
    required this.durationMilliseconds,
    required this.activityRatio,
    required this.clippingRatio,
    required this.estimatedSnrDb,
  });

  final int durationMilliseconds;
  final double activityRatio;
  final double clippingRatio;

  /// How far the loud part of the clip stands above the room, in dB.
  ///
  /// Not a quality score: it is the one variable measured to move cry recall.
  /// Against the held-out corpus the gate recalls 0.96 of cries at +20 dB and
  /// 0.58 at 0 dB (`ml/data/reports/gate_in_the_wild.json`), so a parent whose
  /// recording was made next to a television needs telling that "no cry
  /// detected" may be a miss rather than an answer.
  final double estimatedSnrDb;

  static const int sampleRateHz = 16000;
  static const int frameSize = 400; // 25 ms at 16 kHz
  static const int hopSize = 160; // 10 ms at 16 kHz

  /// Absolute floor, in int16 units, below which a frame is digital silence.
  ///
  /// This is only a guard against an all-zero clip. The activity decision
  /// itself is relative — see [adaptiveActivityFloor].
  static const double silenceFloorRms = 40;
  static const int clipThreshold = 32000;

  factory AudioSignalMetrics.fromPcm(
    Int16List samples, {
    int sampleRateHz = AudioSignalMetrics.sampleRateHz,
  }) {
    return AudioSignalMetrics(
      durationMilliseconds: (samples.length / sampleRateHz * 1000).round(),
      activityRatio: _activityRatio(samples),
      clippingRatio: _clippingRatio(samples),
      estimatedSnrDb: _estimatedSnrDb(samples),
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

    final frameRms = _frameRms(samples);
    if (frameRms.isEmpty) return 0;

    final floor = adaptiveActivityFloor(frameRms);
    var activeFrames = 0;
    for (final rms in frameRms) {
      if (rms >= floor) activeFrames++;
    }
    return activeFrames / frameRms.length;
  }

  /// Loud-to-quiet ratio within this clip, using the same 20th percentile
  /// [adaptiveActivityFloor] treats as room tone. The 90th percentile stands in
  /// for the signal so a single door slam cannot inflate it.
  static double _estimatedSnrDb(Int16List samples) {
    if (samples.length < frameSize) return 0;
    final frameRms = _frameRms(samples);
    if (frameRms.length < 5) return 0;

    final sorted = Float64List.fromList(frameRms)..sort();
    // One int16 unit is the quantisation floor; a digitally silent room would
    // otherwise divide by zero and report an infinite ratio.
    final noise = max(sorted[(sorted.length * .2).floor()], 1.0);
    final signal = sorted[(sorted.length * .9).floor()];
    if (signal <= noise) return 0;
    return 20 * log(signal / noise) / ln10;
  }

  static Float64List _frameRms(Int16List samples) {
    final frameCount = 1 + (samples.length - frameSize) ~/ hopSize;
    if (frameCount <= 0) return Float64List(0);
    final result = Float64List(frameCount);
    for (var frame = 0; frame < frameCount; frame++) {
      final start = frame * hopSize;
      var sumSquares = 0.0;
      for (var index = start; index < start + frameSize; index++) {
        final value = samples[index].toDouble();
        sumSquares += value * value;
      }
      result[frame] = sqrt(sumSquares / frameSize);
    }
    return result;
  }
}

/// Energy floor derived from the clip itself rather than a fixed amplitude.
///
/// A fixed threshold — this file used to require an RMS of 500 — encodes an
/// assumption about microphone gain that no handset honours. Input gain varies
/// by an order of magnitude across devices, so the same newborn two metres away
/// clears the bar on one phone and reads as silence on another. That is how a
/// genuine cry ended up rejected before it ever reached the model.
///
/// What actually distinguishes signal from room tone is a ratio: how far the
/// loud part stands out from the rest of this particular clip.
///
/// The peak-relative term leads deliberately. Deriving the floor from the noise
/// floor alone breaks on continuously loud audio — a cry with no pauses has a
/// 20th percentile close to its peak, and any multiple of that excludes every
/// frame, making the whole recording read as silence.
double adaptiveActivityFloor(Float64List frameRms) {
  if (frameRms.isEmpty) return double.infinity;
  final sorted = Float64List.fromList(frameRms)..sort();
  final noiseFloor = sorted[(sorted.length * .2).floor()];
  final peak = sorted.last;

  // Lift the floor above a noisy room, but never past half the peak, so the
  // loudest frames always survive.
  final noiseAware = min(noiseFloor * 2.5, peak * .5);
  return max(max(peak * .15, noiseAware), AudioSignalMetrics.silenceFloorRms);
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
