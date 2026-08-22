/// [notCry] is deliberately distinct from [uncertain]. "We could not tell which
/// need this is" and "this recording is not an infant cry" are different claims,
/// and collapsing them tells a parent the app is unsure when it is in fact
/// confident. Appended last so persisted records keep parsing by name.
enum CryNeed { hunger, discomfort, fussiness, uncertain, notCry }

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
      need != CryNeed.uncertain && need != CryNeed.notCry;

  /// Wire name for the backend contract and ai_platform.prediction_label.
  String get wireLabel => switch (need) {
        CryNeed.hunger => 'hunger',
        CryNeed.discomfort => 'discomfort',
        CryNeed.fussiness => 'fussiness',
        CryNeed.uncertain => 'uncertain',
        CryNeed.notCry => 'not_cry',
      };

  String get label => switch (need) {
        CryNeed.hunger => 'Açlık',
        CryNeed.discomfort => 'Rahatsızlık / ağrı',
        CryNeed.fussiness => 'Huzursuzluk',
        CryNeed.uncertain => 'Emin değiliz',
        CryNeed.notCry => 'Bebek ağlaması algılanmadı',
      };

  String get confidenceLabel => switch (confidence) {
        Confidence.low => 'Düşük güven',
        Confidence.medium => 'Orta güven',
        Confidence.high => 'Yüksek güven',
      };
}
