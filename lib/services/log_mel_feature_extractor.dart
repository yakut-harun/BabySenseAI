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

  Float32List pcmToModelInput(Int16List pcmSamples) {
    return _buildModelInputFromParts(
      pcmSamples: pcmSamples,
      nFft: nFft,
      hopLength: hopLength,
      nMels: nMels,
      timeFrames: timeFrames,
      melBasisFlat: _melBasisFlat,
      melBasisWidth: _melBasisWidth,
    );
  }

  /// Runs the heavy FFT + mel pipeline off the UI thread.
  Future<Float32List> pcmToModelInputAsync(Int16List pcmSamples) {
    return compute(
      _buildModelInput,
      _FeatureExtractRequest(
        pcmSamples: pcmSamples,
        nFft: nFft,
        hopLength: hopLength,
        nMels: nMels,
        timeFrames: timeFrames,
        melBasisFlat: _melBasisFlat,
        melBasisWidth: _melBasisWidth,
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
  });

  final Int16List pcmSamples;
  final int nFft;
  final int hopLength;
  final int nMels;
  final int timeFrames;
  final Float64List melBasisFlat;
  final int melBasisWidth;
}

Float32List _buildModelInput(_FeatureExtractRequest request) {
  return _buildModelInputFromParts(
    pcmSamples: request.pcmSamples,
    nFft: request.nFft,
    hopLength: request.hopLength,
    nMels: request.nMels,
    timeFrames: request.timeFrames,
    melBasisFlat: request.melBasisFlat,
    melBasisWidth: request.melBasisWidth,
  );
}

Float32List _buildModelInputFromParts({
  required Int16List pcmSamples,
  required int nFft,
  required int hopLength,
  required int nMels,
  required int timeFrames,
  required Float64List melBasisFlat,
  required int melBasisWidth,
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
  final cropped = _fitTimeFrames(
    values: normalized,
    nMels: nMels,
    timeFrames: timeFrames,
  );

  // Channel-last (H, W, C) layout, matching both the classifier's reshape and
  // np.stack([log_mel] * 3, axis=-1) in training. A channel-first layout here
  // would silently feed the model a scrambled image.
  final input = Float32List(nMels * timeFrames * 3);
  var offset = 0;
  for (var mel = 0; mel < nMels; mel++) {
    for (var frame = 0; frame < timeFrames; frame++) {
      final value = cropped[mel * timeFrames + frame];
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

Float64List _fitTimeFrames({
  required Float64List values,
  required int nMels,
  required int timeFrames,
}) {
  final frameCount = values.length ~/ nMels;
  final output = Float64List(nMels * timeFrames);
  if (frameCount >= timeFrames) {
    // Pick the most energetic contiguous window instead of a fixed centre
    // crop, so a cry at the start or end of the recording still reaches the
    // model. Mirrors ml/training/features.py exactly (schema logmel-v2).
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
    for (var mel = 0; mel < nMels; mel++) {
      for (var frame = 0; frame < timeFrames; frame++) {
        output[mel * timeFrames + frame] =
            values[mel * frameCount + bestStart + frame];
      }
    }
    return output;
  }

  for (var mel = 0; mel < nMels; mel++) {
    for (var frame = 0; frame < frameCount; frame++) {
      output[mel * timeFrames + frame] = values[mel * frameCount + frame];
    }
  }
  return output;
}
