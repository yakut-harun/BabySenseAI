/// Describes whether on-device ML components loaded successfully at startup.
final class AnalysisRuntime {
  const AnalysisRuntime({
    required this.featureExtractorReady,
    required this.classifierReady,
    this.cryGateReady = false,
    this.modelVersion,
    this.loadError,
    this.isLoading = false,
  });

  const AnalysisRuntime.loading()
      : featureExtractorReady = false,
        classifierReady = false,
        cryGateReady = false,
        modelVersion = null,
        loadError = null,
        isLoading = true;

  final bool featureExtractorReady;
  final bool classifierReady;

  /// Whether the learned cry/not-cry gate loaded.
  ///
  /// This is the model the app's answer now depends on, so it is what
  /// [isReady] reports. [classifierReady] describes the care-need classifier,
  /// which is disabled by default and whose absence changes nothing a parent
  /// sees — see docs/MODEL_CARD.md.
  final bool cryGateReady;
  final String? modelVersion;
  final String? loadError;
  final bool isLoading;

  bool get isReady => featureExtractorReady && cryGateReady;

  String get statusLabel {
    if (isLoading) return 'Ağlama tespiti yükleniyor...';
    return switch ((featureExtractorReady, cryGateReady)) {
      (true, true) => 'Ağlama tespiti hazır',
      (true, false) => 'Özellik çıkarıcı hazır · ağlama modeli yüklenemedi',
      (false, true) => 'Ağlama modeli yüklü · özellik çıkarıcı eksik',
      (false, false) => 'Ağlama tespiti yüklenemedi',
    };
  }

  String? get detailMessage {
    if (isLoading) {
      return 'Model dosyaları arka planda yükleniyor; bu birkaç saniye sürebilir.';
    }
    if (isReady) {
      return modelVersion == null ? null : 'Model: $modelVersion';
    }
    return loadError ??
        'Ses kaydı alınabilir; ağlama tespiti yüklendiğinde sonuç üretilir.';
  }
}
