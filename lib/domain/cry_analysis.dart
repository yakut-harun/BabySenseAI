enum CryNeed { hunger, discomfort, fussiness, uncertain }

enum Confidence { low, medium, high }

class CryAnalysis {
  const CryAnalysis({
    required this.need,
    required this.confidence,
    required this.probability,
    required this.advice,
    required this.createdAt,
    this.isDemo = false,
  });

  final CryNeed need;
  final Confidence confidence;
  final double probability;
  final List<String> advice;
  final DateTime createdAt;
  final bool isDemo;

  String get label => switch (need) {
        CryNeed.hunger => 'Açlık',
        CryNeed.discomfort => 'Rahatsızlık / ağrı',
        CryNeed.fussiness => 'Huzursuzluk',
        CryNeed.uncertain => 'Emin değiliz',
      };

  String get confidenceLabel => switch (confidence) {
        Confidence.low => 'Düşük güven',
        Confidence.medium => 'Orta güven',
        Confidence.high => 'Yüksek güven',
      };
}
