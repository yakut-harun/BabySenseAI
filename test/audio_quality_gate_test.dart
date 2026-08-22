import 'package:babysense_ai/services/audio_quality_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const gate = AudioQualityGate();

  test('accepts a clear non-clipped clip', () {
    final result = gate.evaluate(
      durationMilliseconds: 9000,
      speechOrCryActivityRatio: .4,
      clippingRatio: .01,
    );

    expect(result.isAccepted, isTrue);
  });

  test('accepts a capture that lost time to recorder lag', () {
    // The recorder targets 10 s but the stream can deliver less. The model
    // only consumes a 2.56 s window, so refusing this clip would cost the
    // parent an answer for nothing.
    final result = gate.evaluate(
      durationMilliseconds: 7200,
      speechOrCryActivityRatio: .3,
      clippingRatio: .01,
    );

    expect(result.isAccepted, isTrue);
  });

  test('accepts a quiet recording with sparse activity', () {
    // Activity is measured against the clip's own noise floor, so a distant
    // newborn with long pauses must still pass. A fixed loudness rule here is
    // what previously rejected genuine cries before inference ran.
    final result = gate.evaluate(
      durationMilliseconds: 10000,
      speechOrCryActivityRatio: .12,
      clippingRatio: 0,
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
    expect(result.message, contains('çok kısa'));
  });

  test('rejects a clip with no measurable activity', () {
    final result = gate.evaluate(
      durationMilliseconds: 10000,
      speechOrCryActivityRatio: 0,
      clippingRatio: 0,
    );

    expect(result.isAccepted, isFalse);
    expect(result.message, contains('ses algılanmadı'));
  });

  test('rejects a clipped recording', () {
    final result = gate.evaluate(
      durationMilliseconds: 10000,
      speechOrCryActivityRatio: .5,
      clippingRatio: .2,
    );

    expect(result.isAccepted, isFalse);
    expect(result.message, contains('yüksek sesli'));
  });
}
