import 'dart:math';
import 'dart:typed_data';

import 'package:babysense_ai/domain/cry_analysis.dart';
import 'package:babysense_ai/services/audio_capture_service.dart';
import 'package:babysense_ai/services/audio_quality_gate.dart';
import 'package:babysense_ai/services/audio_signal_metrics.dart';
import 'package:babysense_ai/services/capture_audio_analysis_service.dart';
import 'package:flutter_test/flutter_test.dart';

final class FakeAudioCaptureService implements AudioCapturePort {
  FakeAudioCaptureService({
    required this.clip,
    this.grantPermission = true,
  });

  final CapturedAudioClip clip;
  final bool grantPermission;

  @override
  Future<bool> hasPermission() async => grantPermission;

  @override
  Future<bool> requestPermission() async => grantPermission;

  @override
  Future<CapturedAudioClip> record({
    int durationSeconds = 10,
    void Function(double progress)? onProgress,
  }) async {
    onProgress?.call(0.5);
    onProgress?.call(1);
    return clip;
  }
}

/// Voiced clip at [f0Hz] with a harmonic stack, as a real voice produces.
Int16List syntheticVoicedClip({
  required double f0Hz,
  int seconds = 10,
  double amplitude = 8000,
}) {
  final sampleCount = AudioSignalMetrics.sampleRateHz * seconds;
  final samples = Int16List(sampleCount);
  for (var index = 0; index < samples.length; index++) {
    final phase = 2 * pi * f0Hz * index / AudioSignalMetrics.sampleRateHz;
    var value = 0.0;
    for (var harmonic = 1; harmonic <= 5; harmonic++) {
      value += sin(phase * harmonic) / harmonic;
    }
    samples[index] = (amplitude * value / 3).round().clamp(-32768, 32767);
  }
  return samples;
}

/// Infant-range pitch, so the clip reaches the classifier stage.
Int16List syntheticActiveClip({int seconds = 10}) =>
    syntheticVoicedClip(f0Hz: 450, seconds: seconds);

/// Adult-range pitch — the case that used to come back as a care need.
Int16List syntheticAdultSpeechClip({int seconds = 10}) =>
    syntheticVoicedClip(f0Hz: 130, seconds: seconds);

void main() {
  group('AudioSignalMetrics', () {
    test('detects active non-clipped synthetic clip', () {
      final metrics = AudioSignalMetrics.fromPcm(syntheticActiveClip());

      expect(metrics.durationMilliseconds, 10000);
      expect(metrics.activityRatio, greaterThan(0.2));
      expect(metrics.clippingRatio, lessThan(0.05));
    });
  });

  group('CaptureAudioAnalysisService', () {
    test('returns uncertain when permission is denied', () async {
      final service = CaptureAudioAnalysisService(
        capture: FakeAudioCaptureService(
          grantPermission: false,
          clip: CapturedAudioClip(pcmSamples: syntheticActiveClip()),
        ),
      );

      final result = await service.analyse();

      expect(result.isDemo, isFalse);
      expect(result.need, CryNeed.uncertain);
      expect(result.advice.first, contains('Mikrofon izni'));
    });

    test('returns uncertain guidance when quality gate rejects clip', () async {
      final service = CaptureAudioAnalysisService(
        capture: FakeAudioCaptureService(
          clip: CapturedAudioClip(pcmSamples: Int16List(16000)),
        ),
        qualityGate: const AudioQualityGate(),
      );

      final result = await service.analyse();

      expect(result.need, CryNeed.uncertain);
      expect(result.advice.first, contains('çok kısa'));
    });

    test('rejects an adult voice instead of naming a care need', () async {
      // The regression this whole path exists for: the need classifier is a
      // closed-set softmax, so without a gate an adult talking came back as
      // "hunger" with a confidence figure attached.
      final service = CaptureAudioAnalysisService(
        capture: FakeAudioCaptureService(
          clip: CapturedAudioClip(pcmSamples: syntheticAdultSpeechClip()),
        ),
      );

      final result = await service.analyse();

      expect(result.need, CryNeed.notCry);
      expect(result.hasNeedPrediction, isFalse);
      expect(result.advice.first, contains('bebek ağlaması gibi gelmedi'));
    });

    test('rejects silence as not a cry rather than guessing', () async {
      final service = CaptureAudioAnalysisService(
        capture: FakeAudioCaptureService(
          clip: CapturedAudioClip(
            pcmSamples: Int16List(AudioSignalMetrics.sampleRateHz * 10),
          ),
        ),
      );

      final result = await service.analyse();

      expect(result.hasNeedPrediction, isFalse);
    });

    test('says so plainly when the cry model could not be loaded', () async {
      // Without the gate the app cannot answer its one question, so it must
      // not fall through to something that looks like a result.
      final service = CaptureAudioAnalysisService(
        capture: FakeAudioCaptureService(
          clip: CapturedAudioClip(pcmSamples: syntheticActiveClip()),
        ),
      );

      final result = await service.analyse();

      expect(result.isDemo, isFalse);
      expect(result.need, CryNeed.uncertain);
      expect(result.hasNeedPrediction, isFalse);
      expect(result.advice.first, contains('Kayıt kalitesi'));
    });

    test('never names a care need, whatever the clip', () async {
      // The product claim this pipeline is built around: the need classifier
      // is at the majority-class baseline on this corpus, so no path through
      // analyse() may return hunger, discomfort or fussiness while
      // needClassificationEnabled is off. See docs/MODEL_CARD.md.
      for (final pcm in [
        syntheticActiveClip(),
        syntheticAdultSpeechClip(),
        Int16List(AudioSignalMetrics.sampleRateHz * 10),
      ]) {
        final result = await CaptureAudioAnalysisService(
          capture: FakeAudioCaptureService(
            clip: CapturedAudioClip(pcmSamples: pcm),
          ),
        ).analyse();

        expect(
          result.hasNeedPrediction,
          isFalse,
          reason: 'analyse() returned ${result.need.name}',
        );
      }
    });

    test('need classification stays off by default', () {
      expect(
        CaptureAudioAnalysisService(
          capture: FakeAudioCaptureService(
            clip: CapturedAudioClip(pcmSamples: syntheticActiveClip()),
          ),
        ).needClassificationEnabled,
        isFalse,
      );
    });
  });
}
