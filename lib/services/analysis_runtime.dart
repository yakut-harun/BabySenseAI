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

  /// Whether the learned cry/not-cry gate loaded. Its absence is not fatal —
  /// the pitch-based acoustic gate still runs — so it is excluded from
  /// [isReady] and reported separately.
  final bool cryGateReady;
  final String? modelVersion;
  final String? loadError;
  final bool isLoading;

  bool get isReady => featureExtractorReady && classifierReady;

  String get statusLabel {
    if (isLoading) return 'Analiz modeli yükleniyor...';
    return switch ((featureExtractorReady, classifierReady)) {
      (true, true) => 'Analiz modeli hazır',
      (true, false) => 'Özellik çıkarıcı hazır · model yüklenemedi',
      (false, true) => 'Model yüklü · özellik çıkarıcı eksik',
      (false, false) => 'Analiz modeli yüklenemedi',
    };
  }

  String? get detailMessage {
    if (isLoading) {
      return 'Model dosyaları arka planda yükleniyor; bu birkaç saniye sürebilir.';
    }
    if (isReady) {
      final gate = cryGateReady ? '' : ' · ağlama kapısı yüklenemedi';
      return modelVersion == null ? null : 'Model: $modelVersion$gate';
    }
    return loadError ??
        'Ses kaydı alınabilir; sınıflandırma bir sonraki adımda devreye girer.';
  }
}
