import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';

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
      melBasisFlat: Float64List.fromList(basis.expand((row) => row).cast<double>()),
      melBasisWidth: basis.first.length,
    );
    return _cached!;
  }

  Float32List pcmToModelInput(Int16List pcmSamples) {
    final samples = Float64List(pcmSamples.length);
    for (var index = 0; index < pcmSamples.length; index++) {
      samples[index] = pcmSamples[index] / 32768.0;
    }

    final frames = _powerMelSpectrogram(samples);
    final normalized = _normalizeMinMax(frames);
    final cropped = _fitTimeFrames(normalized);

    final input = Float32List(nMels * timeFrames * 3);
    var offset = 0;
    for (var channel = 0; channel < 3; channel++) {
      for (var mel = 0; mel < nMels; mel++) {
        for (var frame = 0; frame < timeFrames; frame++) {
          input[offset++] = cropped[mel * timeFrames + frame];
        }
      }
    }
    return input;
  }

  Float64List _powerMelSpectrogram(Float64List samples) {
    final frameCount = max(1, 1 + ((samples.length - nFft) / hopLength).floor());
    final powerSpec = Float64List(nMels * frameCount);

    for (var frameIndex = 0; frameIndex < frameCount; frameIndex++) {
      final start = frameIndex * hopLength;
      final windowed = Float64List(nFft);
      for (var index = 0; index < nFft; index++) {
        final sampleIndex = start + index;
        final sample = sampleIndex < samples.length ? samples[sampleIndex] : 0.0;
        final hann = 0.5 - 0.5 * cos((2 * pi * index) / (nFft - 1));
        windowed[index] = sample * hann;
      }

      final spectrum = _rfftPower(windowed);
      for (var mel = 0; mel < nMels; mel++) {
        var energy = 0.0;
        for (var bin = 0; bin < _melBasisWidth; bin++) {
          final weight = _melBasisFlat[mel * _melBasisWidth + bin];
          energy += weight * spectrum[bin];
        }
        powerSpec[mel * frameCount + frameIndex] = energy;
      }
    }

    var maxPower = 0.0;
    for (final value in powerSpec) {
      if (value > maxPower) maxPower = value;
    }
    maxPower = max(maxPower, 1e-10);

    final logMel = Float64List(powerSpec.length);
    for (var index = 0; index < powerSpec.length; index++) {
      logMel[index] = 10 * log(powerSpec[index] / maxPower) / ln10;
    }
    return logMel;
  }

  Float64List _rfftPower(Float64List windowed) {
    final n = windowed.length;
    final real = List<double>.from(windowed);
    final imag = List<double>.filled(n, 0);
    _fftInPlace(real, imag);

    final bins = n ~/ 2 + 1;
    final power = Float64List(bins);
    for (var index = 0; index < bins; index++) {
      power[index] = (real[index] * real[index]) + (imag[index] * imag[index]);
    }
    return power;
  }

  void _fftInPlace(List<double> real, List<double> imag) {
    final n = real.length;
    var j = 0;
    for (var i = 0; i < n; i++) {
      if (i < j) {
        final tempReal = real[i];
        final tempImag = imag[i];
        real[i] = real[j];
        imag[i] = imag[j];
        real[j] = tempReal;
        imag[j] = tempImag;
      }
      var bit = n >> 1;
      while (bit <= j) {
        j -= bit;
        bit >>= 1;
      }
      j += bit;
    }

    for (var length = 2; length <= n; length <<= 1) {
      final angle = -2 * pi / length;
      final wStepReal = cos(angle);
      final wStepImag = sin(angle);
      for (var start = 0; start < n; start += length) {
        var wReal = 1.0;
        var wImag = 0.0;
        for (var offset = 0; offset < length ~/ 2; offset++) {
          final evenIndex = start + offset;
          final oddIndex = evenIndex + length ~/ 2;
          final oddReal =
              wReal * real[oddIndex] - wImag * imag[oddIndex];
          final oddImag =
              wReal * imag[oddIndex] + wImag * real[oddIndex];
          final evenReal = real[evenIndex];
          final evenImag = imag[evenIndex];
          real[evenIndex] = evenReal + oddReal;
          imag[evenIndex] = evenImag + oddImag;
          real[oddIndex] = evenReal - oddReal;
          imag[oddIndex] = evenImag - oddImag;
          final nextWReal = wReal * wStepReal - wImag * wStepImag;
          wImag = wReal * wStepImag + wImag * wStepReal;
          wReal = nextWReal;
        }
      }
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

  Float64List _fitTimeFrames(Float64List values) {
    final frameCount = values.length ~/ nMels;
    final output = Float64List(nMels * timeFrames);
    if (frameCount >= timeFrames) {
      final start = (frameCount - timeFrames) ~/ 2;
      for (var mel = 0; mel < nMels; mel++) {
        for (var frame = 0; frame < timeFrames; frame++) {
          output[mel * timeFrames + frame] =
              values[mel * frameCount + start + frame];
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
}
