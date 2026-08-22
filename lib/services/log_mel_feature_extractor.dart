import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Matches librosa.power_to_db defaults, which ml/training/features.py relies on.
const double _amin = 1e-10;
const double _topDb = 80.0;

/// Converts 16 kHz mono PCM into a log-Mel RGB tensor aligned with ml/training/features.py.
final class LogMelFeatureExtractor {
  LogMelFeatureExtractor._({
    required this.sampleRateHz,
    required this.nFft,
    required this.hopLength,
    required this.nMels,
    required this.timeFrames,
    required Float64List melBasisFlat,
    required int melBasisWidth,
  })  : _melBasisFlat = melBasisFlat,
        _melBasisWidth = melBasisWidth;

  final int sampleRateHz;
  final int nFft;
  final int hopLength;
  final int nMels;
  final int timeFrames;
  final Float64List _melBasisFlat;
  final int _melBasisWidth;

  static LogMelFeatureExtractor? _cached;

  static Future<LogMelFeatureExtractor> load() async {
    if (_cached != null) return _cached!;
    final configRaw =
        await rootBundle.loadString('assets/models/preprocessing_config.json');
    final config = jsonDecode(configRaw) as Map<String, dynamic>;
    final basisRaw = await rootBundle.loadString('assets/models/mel_basis.json');
    final basis = (jsonDecode(basisRaw) as List<dynamic>)
        .map((row) => (row as List<dynamic>).map((value) => (value as num).toDouble()).toList())
        .toList(growable: false);

    _cached = LogMelFeatureExtractor._(
      sampleRateHz: config['sampleRateHz'] as int,
      nFft: config['nFft'] as int,
      hopLength: config['hopLength'] as int,
      nMels: config['nMels'] as int,
      timeFrames: config['timeFrames'] as int,
      melBasisFlat: Float64List.fromList(basis.expand((row) => row).cast<double>().toList()),
      melBasisWidth: basis.first.length,
    );
    return _cached!;
  }

  /// Default number of windows scored per clip.
  ///
  /// A 10 s recording holds about four non-overlapping 2.56 s windows, so five
  /// covers the clip with a little overlap. Each extra window costs one more
  /// interpreter run, not another spectrogram.
  static const int defaultWindowCount = 5;

  Float32List pcmToModelInput(Int16List pcmSamples) =>
      _buildModelWindowsFromParts(
        pcmSamples: pcmSamples,
        nFft: nFft,
        hopLength: hopLength,
        nMels: nMels,
        timeFrames: timeFrames,
        melBasisFlat: _melBasisFlat,
        melBasisWidth: _melBasisWidth,
        maxWindows: 1,
      ).first;

  /// Runs the heavy FFT + mel pipeline off the UI thread.
  Future<Float32List> pcmToModelInputAsync(Int16List pcmSamples) async =>
      (await pcmToModelWindowsAsync(pcmSamples, maxWindows: 1)).first;

  /// Several tensors covering the clip, most energetic window first.
  ///
  /// A parent records ten seconds but the model only sees 2.56 of them, so a
  /// single crop throws away most of the evidence. The spectrogram is computed
  /// once and sliced, which matters twice over: it is the expensive step, and
  /// min-max normalisation runs across the whole clip exactly as
  /// ml/training/features.py does it, so every window stays in the
  /// distribution the model was trained on.
  ///
  /// Element 0 is always the window [pcmToModelInput] would have returned, so
  /// callers can treat the extra windows as refinement over today's decision
  /// rather than a different one.
  Future<List<Float32List>> pcmToModelWindowsAsync(
    Int16List pcmSamples, {
    int maxWindows = defaultWindowCount,
  }) {
    return compute(
      _buildModelWindows,
      _FeatureExtractRequest(
        pcmSamples: pcmSamples,
        nFft: nFft,
        hopLength: hopLength,
        nMels: nMels,
        timeFrames: timeFrames,
        melBasisFlat: _melBasisFlat,
        melBasisWidth: _melBasisWidth,
        maxWindows: maxWindows,
      ),
    );
  }
}

@immutable
final class _FeatureExtractRequest {
  const _FeatureExtractRequest({
    required this.pcmSamples,
    required this.nFft,
    required this.hopLength,
    required this.nMels,
    required this.timeFrames,
    required this.melBasisFlat,
    required this.melBasisWidth,
    required this.maxWindows,
  });

  final Int16List pcmSamples;
  final int nFft;
  final int hopLength;
  final int nMels;
  final int timeFrames;
  final Float64List melBasisFlat;
  final int melBasisWidth;
  final int maxWindows;
}

List<Float32List> _buildModelWindows(_FeatureExtractRequest request) {
  return _buildModelWindowsFromParts(
    pcmSamples: request.pcmSamples,
    nFft: request.nFft,
    hopLength: request.hopLength,
    nMels: request.nMels,
    timeFrames: request.timeFrames,
    melBasisFlat: request.melBasisFlat,
    melBasisWidth: request.melBasisWidth,
    maxWindows: request.maxWindows,
  );
}

List<Float32List> _buildModelWindowsFromParts({
  required Int16List pcmSamples,
  required int nFft,
  required int hopLength,
  required int nMels,
  required int timeFrames,
  required Float64List melBasisFlat,
  required int melBasisWidth,
  required int maxWindows,
}) {
  final samples = Float64List(pcmSamples.length);
  for (var index = 0; index < pcmSamples.length; index++) {
    samples[index] = pcmSamples[index] / 32768.0;
  }

  final frames = _powerMelSpectrogram(
    samples: samples,
    nFft: nFft,
    hopLength: hopLength,
    nMels: nMels,
    melBasisFlat: melBasisFlat,
    melBasisWidth: melBasisWidth,
  );
  final normalized = _normalizeMinMax(frames);
  final frameCount = normalized.length ~/ nMels;

  final starts = _windowStarts(
    values: normalized,
    nMels: nMels,
    frameCount: frameCount,
    timeFrames: timeFrames,
    maxWindows: maxWindows,
  );

  return [
    for (final start in starts)
      _tensorForWindow(
        values: normalized,
        nMels: nMels,
        frameCount: frameCount,
        timeFrames: timeFrames,
        start: start,
      ),
  ];
}

/// Frame offsets to score, most energetic first.
///
/// Returns a single offset when the clip is shorter than one window.
List<int> _windowStarts({
  required Float64List values,
  required int nMels,
  required int frameCount,
  required int timeFrames,
  required int maxWindows,
}) {
  final lastStart = frameCount - timeFrames;
  if (lastStart <= 0) return const [0];

  final starts = <int>[
    _mostEnergeticStart(
      values: values,
      nMels: nMels,
      frameCount: frameCount,
      timeFrames: timeFrames,
    ),
  ];
  if (maxWindows <= 1) return starts;

  // Half a window apart, so two "different" windows never share most of their
  // content and cast what is effectively the same vote twice.
  final minSeparation = timeFrames ~/ 2;
  for (var index = 0; index < maxWindows; index++) {
    final candidate = (lastStart * index / (maxWindows - 1)).round();
    final tooClose = starts.any(
      (existing) => (existing - candidate).abs() < minSeparation,
    );
    if (tooClose) continue;
    starts.add(candidate);
    if (starts.length >= maxWindows) break;
  }
  return starts;
}

Float32List _tensorForWindow({
  required Float64List values,
  required int nMels,
  required int frameCount,
  required int timeFrames,
  required int start,
}) {
  // Channel-last (H, W, C) layout, matching both the classifier's reshape and
  // np.stack([log_mel] * 3, axis=-1) in training. A channel-first layout here
  // would silently feed the model a scrambled image.
  final input = Float32List(nMels * timeFrames * 3);
  var offset = 0;
  for (var mel = 0; mel < nMels; mel++) {
    for (var frame = 0; frame < timeFrames; frame++) {
      final sourceFrame = start + frame;
      // Clips shorter than one window are zero-padded on the right, exactly as
      // np.pad does in ml/training/features.py.
      final value = sourceFrame < frameCount
          ? values[mel * frameCount + sourceFrame]
          : 0.0;
      input[offset++] = value;
      input[offset++] = value;
      input[offset++] = value;
    }
  }
  return input;
}

/// Reflect-pads the signal so frame `t` is centred on sample `t * hop`, matching
/// librosa's `center=True` default used during training.
Float64List _centerPad(Float64List samples, int padding) {
  if (samples.isEmpty) return samples;
  final padded = Float64List(samples.length + 2 * padding);
  for (var index = 0; index < padding; index++) {
    final mirrored = min(padding - index, samples.length - 1);
    padded[index] = samples[mirrored];
  }
  padded.setRange(padding, padding + samples.length, samples);
  for (var index = 0; index < padding; index++) {
    final source = samples.length - 2 - index;
    padded[padding + samples.length + index] =
        samples[source < 0 ? 0 : source];
  }
  return padded;
}

Float64List _powerMelSpectrogram({
  required Float64List samples,
  required int nFft,
  required int hopLength,
  required int nMels,
  required Float64List melBasisFlat,
  required int melBasisWidth,
}) {
  final frameCount = max(1, 1 + samples.length ~/ hopLength);
  final padded = _centerPad(samples, nFft ~/ 2);
  final powerSpec = Float64List(nMels * frameCount);
  final dft = _DftTables(nFft);

  // librosa builds the Hann window with fftbins=True, i.e. the periodic variant
  // that divides by nFft rather than nFft - 1.
  final window = Float64List(nFft);
  for (var index = 0; index < nFft; index++) {
    window[index] = 0.5 - 0.5 * cos((2 * pi * index) / nFft);
  }

  final windowed = Float64List(nFft);
  for (var frameIndex = 0; frameIndex < frameCount; frameIndex++) {
    final start = frameIndex * hopLength;
    for (var index = 0; index < nFft; index++) {
      final sampleIndex = start + index;
      final sample = sampleIndex < padded.length ? padded[sampleIndex] : 0.0;
      windowed[index] = sample * window[index];
    }

    final spectrum = dft.power(windowed);
    for (var mel = 0; mel < nMels; mel++) {
      var energy = 0.0;
      for (var bin = 0; bin < melBasisWidth; bin++) {
        final weight = melBasisFlat[mel * melBasisWidth + bin];
        energy += weight * spectrum[bin];
      }
      powerSpec[mel * frameCount + frameIndex] = energy;
    }
  }

  var maxPower = 0.0;
  for (final value in powerSpec) {
    if (value > maxPower) maxPower = value;
  }
  maxPower = max(maxPower, _amin);

  final logMel = Float64List(powerSpec.length);
  var maxLog = double.negativeInfinity;
  for (var index = 0; index < powerSpec.length; index++) {
    // Several mel filters are empty at 128 bands over 80-4000 Hz, so their power
    // is exactly zero. librosa.power_to_db floors each bin at amin first; without
    // it the log returns -inf and min-max normalisation turns the whole tensor
    // into NaN.
    final floored = max(powerSpec[index], _amin);
    final value = 10 * log(floored / maxPower) / ln10;
    logMel[index] = value;
    if (value > maxLog) maxLog = value;
  }

  // librosa clips everything more than top_db below the peak. Skipping this
  // widens the range that min-max normalisation sees and shifts every value
  // away from what the model was trained on.
  final floor = maxLog - _topDb;
  for (var index = 0; index < logMel.length; index++) {
    if (logMel[index] < floor) logMel[index] = floor;
  }
  return logMel;
}

/// Real-input DFT with precomputed twiddle factors.
///
/// The previous implementation was a radix-2 FFT, which only works when the
/// transform length is a power of two. nFft is 400, so it indexed past the end
/// of its own buffers and threw before any audio could be classified. A direct
/// transform is O(n * bins) instead of O(n log n), but it runs once per clip on
/// a background isolate and is exact for any length.
final class _DftTables {
  _DftTables(this.n)
      : bins = n ~/ 2 + 1,
        _cos = Float64List((n ~/ 2 + 1) * n),
        _sin = Float64List((n ~/ 2 + 1) * n) {
    for (var bin = 0; bin < bins; bin++) {
      final offset = bin * n;
      for (var index = 0; index < n; index++) {
        final angle = -2 * pi * bin * index / n;
        _cos[offset + index] = cos(angle);
        _sin[offset + index] = sin(angle);
      }
    }
  }

  final int n;
  final int bins;
  final Float64List _cos;
  final Float64List _sin;

  Float64List power(Float64List windowed) {
    final result = Float64List(bins);
    for (var bin = 0; bin < bins; bin++) {
      final offset = bin * n;
      var real = 0.0;
      var imaginary = 0.0;
      for (var index = 0; index < n; index++) {
        final sample = windowed[index];
        real += sample * _cos[offset + index];
        imaginary += sample * _sin[offset + index];
      }
      result[bin] = real * real + imaginary * imaginary;
    }
    return result;
  }
}

Float64List _normalizeMinMax(Float64List values) {
  var minValue = values.first;
  var maxValue = values.first;
  for (final value in values) {
    if (value < minValue) minValue = value;
    if (value > maxValue) maxValue = value;
  }
  final range = max(maxValue - minValue, 1e-8);
  return Float64List.fromList(
    values.map((value) => (value - minValue) / range).toList(growable: false),
  );
}

/// Start frame of the most energetic contiguous window.
///
/// Phone recordings often contain silence before or after the cry, so a fixed
/// centre crop can hand the model mostly room noise. Mirrors the argmax over
/// a boxcar convolution in ml/training/features.py (schema logmel-v2).
int _mostEnergeticStart({
  required Float64List values,
  required int nMels,
  required int frameCount,
  required int timeFrames,
}) {
  var bestStart = 0;
  var currentEnergy = 0.0;
  for (var frame = 0; frame < timeFrames; frame++) {
    for (var mel = 0; mel < nMels; mel++) {
      currentEnergy += values[mel * frameCount + frame];
    }
  }
  var bestEnergy = currentEnergy;
  for (var start = 1; start <= frameCount - timeFrames; start++) {
    final leavingFrame = start - 1;
    final enteringFrame = start + timeFrames - 1;
    for (var mel = 0; mel < nMels; mel++) {
      currentEnergy -= values[mel * frameCount + leavingFrame];
      currentEnergy += values[mel * frameCount + enteringFrame];
    }
    if (currentEnergy > bestEnergy) {
      bestEnergy = currentEnergy;
      bestStart = start;
    }
  }
  return bestStart;
}
