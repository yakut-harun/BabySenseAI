import 'package:babysense_ai/app/app.dart';
import 'package:babysense_ai/app/providers.dart';
import 'package:babysense_ai/data/local/local_store.dart';
import 'package:babysense_ai/services/analysis_runtime.dart';
import 'package:babysense_ai/services/capture_audio_analysis_service.dart';
import 'package:babysense_ai/services/audio_capture_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('BabySenseApp renders splash screen', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalAppStore(
      await SharedPreferences.getInstance(),
      const FlutterSecureStorage(),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStoreProvider.overrideWithValue(store),
          analysisRuntimeProvider.overrideWithValue(
            const AnalysisRuntime(
              featureExtractorReady: false,
              classifierReady: false,
              loadError: 'Test ortamında model yüklenmedi.',
            ),
          ),
          captureAudioAnalysisServiceProvider.overrideWithValue(
            CaptureAudioAnalysisService(
              capture: _NoopCapture(),
            ),
          ),
        ],
        child: const BabySenseApp(),
      ),
    );

    expect(find.text('BabySense AI'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('BabySense AI'), findsWidgets);
  });
}

final class _NoopCapture implements AudioCapturePort {
  @override
  Future<bool> hasPermission() async => false;

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<CapturedAudioClip> record({
    int durationSeconds = 10,
    void Function(double progress)? onProgress,
  }) async {
    throw UnsupportedError('Not used in widget test');
  }
}
