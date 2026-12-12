import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:integration_test/integration_test.dart';
import 'package:go_router/go_router.dart';
import 'package:babysense_ai/app/app.dart';
import 'package:babysense_ai/app/providers.dart';
import 'package:babysense_ai/data/local/local_store.dart';
import 'package:babysense_ai/domain/cry_analysis.dart';
import 'package:babysense_ai/services/ml_bootstrap.dart';
import 'package:babysense_ai/services/analysis_runtime.dart';
import 'package:babysense_ai/services/audio_capture_service.dart';
import 'package:babysense_ai/services/capture_audio_analysis_service.dart';

class FixtureCapture implements AudioCapturePort {
  FixtureCapture(this.samples);
  final Int16List samples;
  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<CapturedAudioClip> record(
          {int durationSeconds = 10,
          void Function(double)? onProgress}) async =>
      CapturedAudioClip(pcmSamples: samples);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('native microphone captures PCM and cancellation stops recording', (tester) async {
    final capture = AudioCaptureService();
    addTearDown(capture.dispose);
    // Permission is granted on the test emulator using adb before this test.
    expect(await capture.hasPermission(), isTrue);
    final clip = await capture.record(durationSeconds: 2);
    expect(clip.sampleRateHz, 16000);
    expect(clip.pcmSamples.length, greaterThan(16000));
    clip.dispose();
    final running = capture.record(durationSeconds: 10);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final cancelled = expectLater(running, throwsA(isA<AudioCaptureCancelled>()));
    await capture.cancel();
    await cancelled;
  });
  testWidgets('native model loads and diary persists a real encrypted note',
      (tester) async {
    final ml = await loadMlComponents();
    expect(ml.featureExtractor, isNotNull);
    expect(ml.cryGate, isNotNull, reason: ml.loadError);
    // Exercise the real TFLite interpreter, not a mock classifier.
    final pcm = Int16List(160000);
    for (var i = 0; i < pcm.length; i++) {
      pcm[i] = (5000 * sin(2 * pi * 450 * i / 16000)).round();
    }
    final input = await ml.featureExtractor!.pcmToModelInputAsync(pcm);
    final probability = ml.cryGate!.cryProbability(input.toList());
    expect(probability.isFinite, isTrue);
    expect(probability, inInclusiveRange(0, 1));
    final service = CaptureAudioAnalysisService(
        capture: FixtureCapture(pcm),
        featureExtractor: ml.featureExtractor,
        cryGate: ml.cryGate);
    final result = await service.analyse();
    expect(result.hasNeedPrediction, isFalse);
    expect(result.need, isNot(CryNeed.uncertain));
    expect(result.recordingDetails?.durationMilliseconds, 10000);

    final store = await LocalAppStore.open();
    final marker =
        'QA note ${DateTime.now().microsecondsSinceEpoch}';
    addTearDown(() => store.updateCareEntries(
        (entries) => entries.where((e) => e.note != marker).toList()));
    await tester.pumpWidget(ProviderScope(overrides: [
      localStoreProvider.overrideWithValue(store),
      analysisRuntimeProvider.overrideWithValue(AnalysisRuntime(
          featureExtractorReady: true,
          classifierReady: false,
          cryGateReady: true,
          modelVersion: ml.cryGate!.modelVersion)),
      captureAudioAnalysisServiceProvider.overrideWithValue(service),
    ], child: const BabySenseApp()));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/diary');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not ekle'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), marker);
    await tester.tap(find.text('Kaydet'));
    for (var attempt = 0;
        attempt < 100 && find.textContaining(marker).evaluate().isEmpty;
        attempt++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
    expect(find.textContaining(marker), findsOneWidget);
    final reopened = await LocalAppStore.open();
    expect(reopened.careEntries.any((e) => e.note == marker), isTrue);
    // Remove only this test's entry; existing emulator data is preserved.
    await store.updateCareEntries(
        (entries) => entries.where((e) => e.note != marker).toList());
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
