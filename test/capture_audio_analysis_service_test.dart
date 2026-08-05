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

Int16List syntheticActiveClip({int seconds = 10}) {
  final sampleCount = AudioSignalMetrics.sampleRateHz * seconds;
  final samples = Int16List(sampleCount);
  for (var index = 0; index < samples.length; index++) {
    samples[index] = (8000 * sin(index / 40)).round();
  }
  return samples;
}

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
      expect(result.advice.first, contains('8 saniye'));
    });

    test('accepts good clip and stays honest without a model', () async {
      final service = CaptureAudioAnalysisService(
        capture: FakeAudioCaptureService(
          clip: CapturedAudioClip(pcmSamples: syntheticActiveClip()),
        ),
      );

      final result = await service.analyse();

      expect(result.isDemo, isFalse);
      expect(result.need, CryNeed.uncertain);
      expect(result.advice.first, contains('Kayıt kalitesi'));
    });
  });
}
