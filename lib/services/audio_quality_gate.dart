/// Lightweight, deterministic checks that must run before inference.
///
/// A platform audio adapter supplies these measurements without retaining the
/// raw clip. The thresholds are conservative MVP defaults and must be tuned
/// against the validated pilot distribution.
final class AudioQualityGate {
  const AudioQualityGate();

  AudioQualityResult evaluate({
    required int durationMilliseconds,
    required double speechOrCryActivityRatio,
    required double clippingRatio,
  }) {
    if (durationMilliseconds < 8000) {
      return const AudioQualityResult.rejected(
        'Kaydı en az 8 saniye sürdürün.',
      );
    }
    if (durationMilliseconds > 12000) {
      return const AudioQualityResult.rejected(
        'Lütfen en fazla 12 saniyelik bir örnek kullanın.',
      );
    }
    if (speechOrCryActivityRatio < .20) {
      return const AudioQualityResult.rejected(
        'Ağlama sesi yeterince net değil. Telefona biraz yaklaşmayı deneyin.',
      );
    }
    if (clippingRatio > .05) {
      return const AudioQualityResult.rejected(
        'Kayıt çok yüksek sesli. Telefonu biraz uzaklaştırmayı deneyin.',
      );
    }
    return const AudioQualityResult.accepted();
  }
}

final class AudioQualityResult {
  const AudioQualityResult.accepted()
      : isAccepted = true,
        message = null;

  const AudioQualityResult.rejected(this.message) : isAccepted = false;

  final bool isAccepted;
  final String? message;
}
