import 'package:babysense_ai/services/audio_quality_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const gate = AudioQualityGate();

  test('accepts an 8–12 second clear non-clipped clip', () {
    final result = gate.evaluate(
      durationMilliseconds: 9000,
      speechOrCryActivityRatio: .4,
      clippingRatio: .01,
    );

    expect(result.isAccepted, isTrue);
  });

  test('rejects clips that are too short', () {
    final result = gate.evaluate(
      durationMilliseconds: 4000,
      speechOrCryActivityRatio: .4,
      clippingRatio: .01,
    );

    expect(result.isAccepted, isFalse);
    expect(result.message, contains('8 saniye'));
  });
}
