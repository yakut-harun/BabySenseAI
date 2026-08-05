import 'package:babysense_ai/domain/cry_analysis.dart';
import 'package:babysense_ai/services/audio_analysis_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('demo service is explicitly marked as non-production output', () async {
    final result = await DemoAudioAnalysisService().analyse();

    expect(result.isDemo, isTrue);
    expect(result.confidence, Confidence.low);
    expect(result.advice, isNotEmpty);
  });
}
