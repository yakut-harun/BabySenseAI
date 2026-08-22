import 'dart:math';
import 'dart:typed_data';

import 'package:babysense_ai/services/cry_acoustic_gate.dart';
import 'package:flutter_test/flutter_test.dart';

/// Voiced source with a glottal-like harmonic stack at [f0].
///
/// Real voices are not pure tones: the discriminator has to survive a signal
/// whose upper harmonics are stronger than its fundamental, which is exactly
/// where a naive autocorrelation tracker reports an octave too high.
Int16List voicedTone({
  required double f0Hz,
  int seconds = 10,
  int harmonics = 6,
  double amplitude = 8000,
  double jitterHz = 0,
  double noiseAmplitude = 0,
  int seed = 7,
}) {
  const sampleRate = 16000;
  final random = Random(seed);
  final samples = Int16List(sampleRate * seconds);
  var phase = 0.0;

  for (var index = 0; index < samples.length; index++) {
    final time = index / sampleRate;
    // Slow vibrato, as in a real cry or an intoned sentence.
    final instantaneous = f0Hz + jitterHz * sin(2 * pi * 4.5 * time);
    phase += 2 * pi * instantaneous / sampleRate;

    var value = 0.0;
    for (var harmonic = 1; harmonic <= harmonics; harmonic++) {
      // Fundamental deliberately weaker than the second and third harmonic.
      final weight = harmonic == 1 ? .35 : 1.0 / harmonic;
      value += weight * sin(phase * harmonic);
    }
    value *= amplitude / harmonics;
    if (noiseAmplitude > 0) {
      value += noiseAmplitude * (random.nextDouble() * 2 - 1);
    }
    samples[index] = value.round().clamp(-32768, 32767);
  }
  return samples;
}

Int16List whiteNoise({int seconds = 10, double amplitude = 3000, int seed = 3}) {
  const sampleRate = 16000;
  final random = Random(seed);
  final samples = Int16List(sampleRate * seconds);
  for (var index = 0; index < samples.length; index++) {
    samples[index] = (amplitude * (random.nextDouble() * 2 - 1)).round();
  }
  return samples;
}

Int16List silence({int seconds = 10}) => Int16List(16000 * seconds);

void main() {
  const gate = CryAcousticGate();

  group('CryAcousticGate', () {
    test('accepts an infant-range cry', () {
      final result = gate.evaluate(
        voicedTone(f0Hz: 450, jitterHz: 25, noiseAmplitude: 300),
      );
      expect(result.isInfantLike, isTrue, reason: result.toString());
      expect(result.medianF0Hz, closeTo(450, 40));
    });

    test('accepts a low newborn cry near the band edge', () {
      final result = gate.evaluate(voicedTone(f0Hz: 330, jitterHz: 15));
      expect(result.isInfantLike, isTrue, reason: result.toString());
    });

    test('rejects adult male speech pitch', () {
      final result = gate.evaluate(voicedTone(f0Hz: 120, jitterHz: 10));
      expect(result.isInfantLike, isFalse, reason: result.toString());
      expect(result.reason, CryAcousticGateReason.pitchTooLow);
    });

    test('rejects adult female speech pitch', () {
      final result = gate.evaluate(voicedTone(f0Hz: 210, jitterHz: 15));
      expect(result.isInfantLike, isFalse, reason: result.toString());
      expect(result.reason, CryAcousticGateReason.pitchTooLow);
    });

    test('rejects broadband noise', () {
      final result = gate.evaluate(whiteNoise());
      expect(result.isInfantLike, isFalse, reason: result.toString());
    });

    test('rejects silence without dividing by zero', () {
      final result = gate.evaluate(silence());
      expect(result.isInfantLike, isFalse, reason: result.toString());
    });

    test('rejects a clip that is too short to analyse', () {
      final result = gate.evaluate(Int16List(512));
      expect(result.reason, CryAcousticGateReason.tooShort);
    });

    test('is insensitive to recording gain', () {
      // The same cry captured by a quiet handset must reach the same verdict;
      // a fixed amplitude threshold is what made distant cries unanalysable.
      final loud = gate.evaluate(voicedTone(f0Hz: 450, amplitude: 12000));
      final quiet = gate.evaluate(voicedTone(f0Hz: 450, amplitude: 900));
      expect(loud.isInfantLike, isTrue, reason: loud.toString());
      expect(quiet.isInfantLike, isTrue, reason: quiet.toString());
    });
  });
}
