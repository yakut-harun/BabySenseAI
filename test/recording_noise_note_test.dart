import 'dart:math';
import 'dart:typed_data';

import 'package:babysense_ai/domain/cry_analysis.dart';
import 'package:babysense_ai/services/audio_signal_metrics.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tone over a noise floor, at a known ratio of amplitudes.
Int16List clipAtSnr(double snrDb) {
  const sampleCount = AudioSignalMetrics.sampleRateHz * 2;
  final noiseAmplitude = 300.0;
  final toneAmplitude = noiseAmplitude * pow(10, snrDb / 20);
  final random = Random(7);
  final samples = Int16List(sampleCount);
  for (var index = 0; index < sampleCount; index++) {
    final noise = (random.nextDouble() * 2 - 1) * noiseAmplitude;
    // Second half carries the tone, so the quiet percentile sees the room and
    // the loud percentile sees the signal, as a real recording does.
    final tone = index > sampleCount ~/ 2
        ? sin(2 * pi * 400 * index / AudioSignalMetrics.sampleRateHz) *
            toneAmplitude
        : 0.0;
    samples[index] = (noise + tone).clamp(-32768, 32767).round();
  }
  return samples;
}

CryAnalysis analysis(CryNeed need, {double? snrDb}) => CryAnalysis(
      need: need,
      confidence: Confidence.medium,
      probability: .8,
      advice: const [],
      createdAt: DateTime(2026, 12, 12),
      recordingDetails: RecordingDetails(
        durationMilliseconds: 10000,
        activityRatio: .4,
        clippingRatio: .01,
        processingMilliseconds: 120,
        estimatedSnrDb: snrDb,
      ),
    );

void main() {
  group('AudioSignalMetrics.estimatedSnrDb', () {
    test('rises with the gap between the signal and the room', () {
      final quiet = AudioSignalMetrics.fromPcm(clipAtSnr(20)).estimatedSnrDb;
      final noisy = AudioSignalMetrics.fromPcm(clipAtSnr(3)).estimatedSnrDb;

      expect(quiet, greaterThan(noisy));
      expect(quiet, greaterThan(RecordingDetails.quietRoomSnrDb));
      expect(noisy, lessThan(RecordingDetails.quietRoomSnrDb));
    });

    test('reports no headroom for a clip that is all room tone', () {
      final random = Random(3);
      final flat = Int16List.fromList(List.generate(
          AudioSignalMetrics.sampleRateHz,
          (_) => ((random.nextDouble() * 2 - 1) * 300).round()));

      expect(AudioSignalMetrics.fromPcm(flat).estimatedSnrDb, lessThan(6));
    });

    test('digital silence cannot report an infinite ratio', () {
      final silence = Int16List(AudioSignalMetrics.sampleRateHz);

      expect(AudioSignalMetrics.fromPcm(silence).estimatedSnrDb, 0);
      expect(AudioSignalMetrics.fromPcm(Int16List(0)).estimatedSnrDb, 0);
    });
  });

  group('CryAnalysis.recordingNoiseNote', () {
    test('a quiet room needs no caveat', () {
      expect(analysis(CryNeed.cryDetected, snrDb: 24).recordingNoiseNote,
          isNull);
    });

    test('an unmeasured recording claims nothing either way', () {
      // History written before the measurement existed must not be presented
      // as having been recorded in a quiet room.
      expect(analysis(CryNeed.cryDetected).recordingNoiseNote, isNull);
      expect(analysis(CryNeed.cryDetected, snrDb: null).recordingNoiseNote,
          isNull);
    });

    test('a noisy room warns that a rejection may be a miss', () {
      final note = analysis(CryNeed.notCry, snrDb: 1).recordingNoiseNote;

      expect(note, isNotNull);
      expect(note, contains('algılanmadı'));
    });

    test('the same room does not undermine a positive detection', () {
      final note = analysis(CryNeed.cryDetected, snrDb: 1).recordingNoiseNote;

      expect(note, isNotNull);
      expect(note, isNot(contains('algılanmadı')));
    });

    test('only a genuinely noisy room is flagged in history', () {
      expect(analysis(CryNeed.notCry, snrDb: 1).wasRecordedInNoise, isTrue);
      expect(analysis(CryNeed.notCry, snrDb: 9).wasRecordedInNoise, isFalse);
      // An unmeasured record must not be labelled noisy on no evidence.
      expect(analysis(CryNeed.notCry).wasRecordedInNoise, isFalse);
    });

    test('moderate background noise is mentioned without alarm', () {
      final note = analysis(CryNeed.notCry, snrDb: 9).recordingNoiseNote;

      expect(note, contains('arka plan'));
    });
  });

  test('history written before the SNR measurement still parses', () {
    final legacy = RecordingDetails.fromJson(const {
      'durationMilliseconds': 10000,
      'activityRatio': .4,
      'clippingRatio': .01,
      'processingMilliseconds': 120,
    });

    expect(legacy.estimatedSnrDb, isNull);
    expect(legacy.toJson().containsKey('estimatedSnrDb'), isFalse);
    expect(
      RecordingDetails.fromJson(
              RecordingDetails.fromJson(const {
                'durationMilliseconds': 10000,
                'activityRatio': .4,
                'clippingRatio': .01,
                'processingMilliseconds': 120,
                'estimatedSnrDb': 12.5,
              }).toJson())
          .estimatedSnrDb,
      12.5,
    );
  });
}
