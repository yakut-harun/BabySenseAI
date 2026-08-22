import 'dart:math';
import 'dart:typed_data';

import 'audio_signal_metrics.dart';

/// Deterministic acoustic check for "is this an infant at all?".
///
/// The need classifier is a closed-set softmax over three cry types, so it
/// hands back a need label for literally any audio — an adult talking, a
/// television, a dog. The learned gate that runs alongside this one was trained
/// on the only non-cry corpus cached in the repo, which is environmental sound
/// with no speech in it, so speech rejection is this class's job.
///
/// The discriminator is fundamental frequency. An infant cry sits around
/// 350–600 Hz; adult speech sits at 85–180 Hz (male) and 165–255 Hz (female).
/// That gap is wide, stable across languages, and cheap to measure.
final class CryAcousticGate {
  const CryAcousticGate({
    this.minMedianF0Hz = 250,
    this.maxMedianF0Hz = 800,
    this.minVoicedFrameRatio = .12,
    this.minInfantBandRatio = .35,
  });

  /// Below this the source is an older child or an adult, not an infant.
  final double minMedianF0Hz;

  /// Above this the estimate is more likely a whistle or squeal artefact.
  final double maxMedianF0Hz;

  /// Fraction of analysed frames that must be voiced at all. A cry is loud and
  /// sustained; a room with a distant television rarely clears this.
  final double minVoicedFrameRatio;

  /// Fraction of voiced frames whose pitch must fall in the infant band.
  ///
  /// Kept well under half deliberately. A cry recorded across a room has frames
  /// the pitch tracker gets wrong, and measured on the real corpus a run of
  /// genuine newborn clips landed at 0.38–0.49 — a 0.5 requirement rejected
  /// them by a hair. Adult speech scores near zero here, so the margin is
  /// cheap.
  final double minInfantBandRatio;

  static const int _sampleRateHz = 16000;
  static const int _frameSize = 640; // 40 ms — two periods at the low end.
  static const int _hopSize = 320; // 20 ms
  static const double _minF0Hz = 60;
  static const double _maxF0Hz = 1000;

  /// Peak correlation a frame needs before its pitch estimate is trusted.
  static const double _voicingThreshold = .32;

  /// Fraction of the global peak a candidate must reach to be accepted as the
  /// fundamental. A periodic signal correlates almost as strongly at every
  /// multiple of its period, so the global maximum lands on an arbitrary
  /// subharmonic; requiring near-peak strength and then taking the shortest
  /// such lag recovers the true fundamental. Set too low, a weak fundamental
  /// gets reported an octave high — which would let adult speech through.
  static const double _octaveTolerance = .85;

  CryAcousticGateResult evaluate(Int16List samples) {
    if (samples.length < _frameSize * 4) {
      return const CryAcousticGateResult._(
        isInfantLike: false,
        reason: CryAcousticGateReason.tooShort,
        medianF0Hz: null,
        voicedFrameRatio: 0,
        infantBandRatio: 0,
      );
    }

    final frameRms = _frameRms(samples);
    final activityFloor = adaptiveActivityFloor(frameRms);

    final pitches = <double>[];
    var analysedFrames = 0;
    final window = Float64List(_frameSize);

    for (var frame = 0; frame < frameRms.length; frame++) {
      if (frameRms[frame] < activityFloor) continue;
      analysedFrames++;

      final start = frame * _hopSize;
      var mean = 0.0;
      for (var index = 0; index < _frameSize; index++) {
        mean += samples[start + index];
      }
      mean /= _frameSize;
      for (var index = 0; index < _frameSize; index++) {
        window[index] = samples[start + index] - mean;
      }

      final f0 = _estimateF0(window);
      if (f0 != null) pitches.add(f0);
    }

    if (analysedFrames == 0) {
      return const CryAcousticGateResult._(
        isInfantLike: false,
        reason: CryAcousticGateReason.noActivity,
        medianF0Hz: null,
        voicedFrameRatio: 0,
        infantBandRatio: 0,
      );
    }

    final voicedRatio = pitches.length / analysedFrames;
    if (pitches.isEmpty || voicedRatio < minVoicedFrameRatio) {
      return CryAcousticGateResult._(
        isInfantLike: false,
        reason: CryAcousticGateReason.notVoiced,
        medianF0Hz: null,
        voicedFrameRatio: voicedRatio,
        infantBandRatio: 0,
      );
    }

    pitches.sort();
    final medianF0 = pitches[pitches.length ~/ 2];
    final inBand = pitches
        .where((value) => value >= minMedianF0Hz && value <= maxMedianF0Hz)
        .length;
    final infantBandRatio = inBand / pitches.length;

    final isInfantLike = medianF0 >= minMedianF0Hz &&
        medianF0 <= maxMedianF0Hz &&
        infantBandRatio >= minInfantBandRatio;

    return CryAcousticGateResult._(
      isInfantLike: isInfantLike,
      reason: isInfantLike
          ? CryAcousticGateReason.accepted
          : (medianF0 < minMedianF0Hz
              ? CryAcousticGateReason.pitchTooLow
              : CryAcousticGateReason.pitchOutOfBand),
      medianF0Hz: medianF0,
      voicedFrameRatio: voicedRatio,
      infantBandRatio: infantBandRatio,
    );
  }

  Float64List _frameRms(Int16List samples) {
    final frameCount = 1 + (samples.length - _frameSize) ~/ _hopSize;
    final result = Float64List(max(frameCount, 0));
    for (var frame = 0; frame < frameCount; frame++) {
      final start = frame * _hopSize;
      var sumSquares = 0.0;
      for (var index = start; index < start + _frameSize; index++) {
        final value = samples[index].toDouble();
        sumSquares += value * value;
      }
      result[frame] = sqrt(sumSquares / _frameSize);
    }
    return result;
  }

  /// Normalised autocorrelation pitch estimate, or null when unvoiced.
  double? _estimateF0(Float64List frame) {
    final minLag = (_sampleRateHz / _maxF0Hz).floor();
    final maxLag = min((_sampleRateHz / _minF0Hz).ceil(), frame.length - 1);
    if (maxLag <= minLag) return null;

    var energy = 0.0;
    for (final value in frame) {
      energy += value * value;
    }
    if (energy <= 0) return null;

    final correlation = Float64List(maxLag + 1);
    var bestScore = 0.0;

    for (var lag = minLag; lag <= maxLag; lag++) {
      var sum = 0.0;
      var lagEnergy = 0.0;
      for (var index = 0; index + lag < frame.length; index++) {
        sum += frame[index] * frame[index + lag];
        lagEnergy += frame[index + lag] * frame[index + lag];
      }
      final denominator = sqrt(energy * lagEnergy);
      final score = denominator > 0 ? sum / denominator : 0.0;
      correlation[lag] = score;
      if (score > bestScore) bestScore = score;
    }

    if (bestScore < _voicingThreshold) return null;

    // Walk up from the shortest lag and take the first local maximum that is
    // nearly as strong as the global peak. The global peak itself is unusable:
    // a 450 Hz cry repeats just as exactly every second and every fourth
    // period, so picking the strongest lag reports 225 Hz or 112 Hz and lands
    // an infant squarely in the adult band.
    final acceptable = bestScore * _octaveTolerance;
    for (var lag = minLag + 1; lag < maxLag; lag++) {
      if (correlation[lag] < acceptable) continue;
      if (correlation[lag] < correlation[lag - 1]) continue;
      if (correlation[lag] < correlation[lag + 1]) continue;

      // Parabolic interpolation around the peak: at 450 Hz the lag grid is only
      // ~13 Hz wide per step, and the median is taken over the whole clip.
      final previous = correlation[lag - 1];
      final next = correlation[lag + 1];
      final denominator = previous - 2 * correlation[lag] + next;
      final offset = denominator == 0 ? 0.0 : .5 * (previous - next) / denominator;
      return _sampleRateHz / (lag + offset.clamp(-.5, .5));
    }

    return null;
  }
}

enum CryAcousticGateReason {
  accepted,
  tooShort,
  noActivity,
  notVoiced,
  pitchTooLow,
  pitchOutOfBand,
}

final class CryAcousticGateResult {
  const CryAcousticGateResult._({
    required this.isInfantLike,
    required this.reason,
    required this.medianF0Hz,
    required this.voicedFrameRatio,
    required this.infantBandRatio,
  });

  final bool isInfantLike;
  final CryAcousticGateReason reason;
  final double? medianF0Hz;
  final double voicedFrameRatio;
  final double infantBandRatio;

  /// Parent-facing explanation. Never states a diagnosis, and never implies the
  /// baby is fine — only that this recording is not one the model can read.
  List<String> get advice => switch (reason) {
        CryAcousticGateReason.accepted => const [],
        CryAcousticGateReason.tooShort => const [
            'Kayıt analiz için fazla kısa.',
            'Yaklaşık 10 saniyelik bir kayıt alın.',
          ],
        CryAcousticGateReason.noActivity => const [
            'Kayıtta belirgin bir ses bulunamadı.',
            'Telefonu bebeğe yaklaştırıp tekrar deneyin.',
          ],
        CryAcousticGateReason.notVoiced => const [
            'Kayıtta bebek ağlaması ayırt edilemedi; ortam gürültüsü baskın.',
            'Televizyon veya müzik varsa kapatıp tekrar deneyin.',
          ],
        CryAcousticGateReason.pitchTooLow => const [
            'Bu kayıt bebek ağlaması gibi gelmedi — ses tonu yetişkin konuşmasına daha yakın.',
            'Yalnızca bebeğin ağlaması duyulacak şekilde tekrar kaydedin.',
          ],
        CryAcousticGateReason.pitchOutOfBand => const [
            'Bu kayıt bebek ağlaması gibi gelmedi.',
            'Yalnızca bebeğin ağlaması duyulacak şekilde tekrar kaydedin.',
          ],
      };

  @override
  String toString() => 'CryAcousticGateResult(${reason.name}, '
      'f0=${medianF0Hz?.toStringAsFixed(1)}Hz, '
      'voiced=${voicedFrameRatio.toStringAsFixed(2)}, '
      'inBand=${infantBandRatio.toStringAsFixed(2)})';
}
