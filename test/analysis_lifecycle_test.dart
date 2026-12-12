import 'dart:async';
import 'dart:typed_data';
import 'package:babysense_ai/app/providers.dart';
import 'package:babysense_ai/data/local/local_store.dart';
import 'package:babysense_ai/data/repositories/local_repositories.dart';
import 'package:babysense_ai/domain/usecases/app_usecases.dart';
import 'package:babysense_ai/services/audio_capture_service.dart';
import 'package:babysense_ai/services/capture_audio_analysis_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PendingCapture implements AudioCapturePort {
  final recorded = Completer<CapturedAudioClip>();
  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<CapturedAudioClip> record(
      {int durationSeconds = 10, void Function(double)? onProgress}) async {
    onProgress?.call(.5);
    return recorded.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'recording remains recording until capture finishes and cancel saves no result',
      () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final store = await LocalAppStore.open();
    final capture = PendingCapture();
    final service = CaptureAudioAnalysisService(capture: capture);
    final vm = AudioRecordViewModel(
        AnalyseCry(LocalAnalysisRepository(store, service)), service);
    final running = vm.startAnalysis();
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.phase, AudioRecordPhase.recording);
    expect(await vm.startAnalysis(), isNull);
    await vm.cancel();
    capture.recorded.complete(CapturedAudioClip(pcmSamples: Int16List(160000)));
    expect(await running, isNull);
    expect(store.analysisHistory, isEmpty);
    expect(vm.state.phase, AudioRecordPhase.idle);
    vm.dispose();
  });
  test('raw PCM is cleared after use', () {
    final samples = Int16List.fromList([123, 234]);
    CapturedAudioClip(pcmSamples: samples).dispose();
    expect(samples, [0, 0]);
  });
}
