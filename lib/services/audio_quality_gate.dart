/// Lightweight, deterministic checks that must run before inference.
///
/// A platform audio adapter supplies these measurements without retaining the
/// raw clip.
///
/// This gate is a backstop, not the content decision. It answers "did we
/// actually capture usable audio?" — whether the clip is an infant cry is
/// decided downstream by [CryAcousticGate] and the learned cry gate, which
/// measure the signal instead of its amplitude and can explain themselves to a
/// parent. Keeping a strict loudness rule here as well is what silently
/// rejected quiet, distant newborn recordings before the model ever saw them.
final class AudioQualityGate {
  const AudioQualityGate();

  /// Recording targets 10 s. The floor is well below that because the model
  /// only consumes a 2.56 s window, so a capture that lost a chunk to recorder
  /// lag still carries everything inference needs — refusing it would cost the
  /// parent an answer for no gain.
  static const int minDurationMilliseconds = 6000;
  static const int maxDurationMilliseconds = 15000;

  /// Backstop only: enough frames stand out from this clip's own noise floor
  /// that something was recorded. The ratio is computed against an adaptive
  /// floor, so this is not a loudness requirement.
  static const double minActivityRatio = .08;

  static const double maxClippingRatio = .05;

  AudioQualityResult evaluate({
    required int durationMilliseconds,
    required double speechOrCryActivityRatio,
    required double clippingRatio,
  }) {
    if (durationMilliseconds < minDurationMilliseconds) {
      return const AudioQualityResult.rejected(
        'Kayıt çok kısa. Lütfen tekrar deneyin ve kaydın tamamlanmasını bekleyin.',
      );
    }
    if (durationMilliseconds > maxDurationMilliseconds) {
      return const AudioQualityResult.rejected(
        'Lütfen en fazla 15 saniyelik bir örnek kullanın.',
      );
    }
    if (speechOrCryActivityRatio < minActivityRatio) {
      return const AudioQualityResult.rejected(
        'Kayıtta ses algılanmadı. Mikrofonun kapalı olmadığından emin olun.',
      );
    }
    if (clippingRatio > maxClippingRatio) {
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
