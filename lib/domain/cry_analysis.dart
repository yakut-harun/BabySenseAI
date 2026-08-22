/// [notCry] is deliberately distinct from [uncertain]. "We could not tell which
/// need this is" and "this recording is not an infant cry" are different claims,
/// and collapsing them tells a parent the app is unsure when it is in fact
/// confident. New values are appended last so persisted records keep parsing
/// by name.
///
/// [cryDetected] is what the app answers today. The three need labels remain
/// because history written by earlier builds still contains them, and because
/// the classifier is still in the tree waiting for a corpus that supports it —
/// see docs/MODEL_CARD.md.
enum CryNeed { hunger, discomfort, fussiness, uncertain, notCry, cryDetected }

enum Confidence { low, medium, high }

class CryAnalysis {
  const CryAnalysis({
    required this.need,
    required this.confidence,
    required this.probability,
    required this.advice,
    required this.createdAt,
    this.isDemo = false,
    this.modelVersion,
    this.featureSchemaVersion,
  });

  final CryNeed need;
  final Confidence confidence;
  final double probability;
  final List<String> advice;
  final DateTime createdAt;
  final bool isDemo;
  final String? modelVersion;

  /// Feature schema the tensor was built with, e.g. `logmel-v2-active-window`.
  ///
  /// Travels with the result rather than being a constant at the call site:
  /// backend calibration telemetry is grouped by it, and a hard-coded value
  /// silently keeps reporting the old schema after the extractor changes.
  final String? featureSchemaVersion;

  /// Whether a care need was actually predicted.
  ///
  /// Callers must not infer this by comparing against a single enum value:
  /// a confidence figure printed next to "bebek ağlaması algılanmadı" would be
  /// the probability of a need the model never claimed.
  bool get hasNeedPrediction =>
      need == CryNeed.hunger ||
      need == CryNeed.discomfort ||
      need == CryNeed.fussiness;

  /// Whether this result answers "was that a cry?" rather than "which need?".
  bool get isCryDetection =>
      need == CryNeed.cryDetected || need == CryNeed.notCry;

  /// Whether a probability may be shown next to [label].
  ///
  /// [notCry] is excluded on purpose: its score is the gate's confidence that
  /// the clip *is* a cry, so a rejection carries a low number and printing it
  /// beside "algılanmadı" reads as the opposite of what it means.
  bool get hasReportableScore =>
      hasNeedPrediction || need == CryNeed.cryDetected;

  /// Heading the result screen puts above [label].
  String get resultHeading => switch (need) {
        CryNeed.hunger ||
        CryNeed.discomfort ||
        CryNeed.fussiness =>
          'En olası ihtiyaç',
        CryNeed.cryDetected || CryNeed.notCry => 'Kayıt sonucu',
        CryNeed.uncertain => 'Sonuç',
      };

  /// Wire name for the backend contract and ai_platform.prediction_label.
  String get wireLabel => switch (need) {
        CryNeed.hunger => 'hunger',
        CryNeed.discomfort => 'discomfort',
        CryNeed.fussiness => 'fussiness',
        CryNeed.uncertain => 'uncertain',
        CryNeed.notCry => 'not_cry',
        CryNeed.cryDetected => 'cry_detected',
      };

  String get label => switch (need) {
        CryNeed.hunger => 'Açlık',
        CryNeed.discomfort => 'Rahatsızlık / ağrı',
        CryNeed.fussiness => 'Huzursuzluk',
        CryNeed.uncertain => 'Emin değiliz',
        CryNeed.notCry => 'Bebek ağlaması algılanmadı',
        CryNeed.cryDetected => 'Bebek ağlaması algılandı',
      };

  String get confidenceLabel => switch (confidence) {
        Confidence.low => 'Düşük güven',
        Confidence.medium => 'Orta güven',
        Confidence.high => 'Yüksek güven',
      };
}
