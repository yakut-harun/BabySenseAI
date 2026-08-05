import '../domain/cry_analysis.dart';

/// Contract for the production adapter.
///
/// The adapter must capture 16 kHz mono PCM only after an explicit microphone
/// permission grant, run local inference, and discard raw audio after analysis.
abstract interface class AudioAnalysisService {
  Future<CryAnalysis> analyse();
}

/// Safe development fallback. It never accesses the microphone and always marks
/// its output as a demo. Replace this only with a validated on-device TFLite
/// implementation after independent model evaluation.
final class DemoAudioAnalysisService implements AudioAnalysisService {
  @override
  Future<CryAnalysis> analyse() async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    return CryAnalysis(
      need: CryNeed.fussiness,
      confidence: Confidence.low,
      probability: .46,
      advice: const [
        'Bebeğin bezini, ortam sıcaklığını ve kıyafetini kontrol edin.',
        'Nazik temas veya sakin bir ortam deneyin.',
        'Ağlama sürerse veya endişe duyarsanız sağlık uzmanına başvurun.',
      ],
      createdAt: DateTime.now(),
      isDemo: true,
    );
  }
}
