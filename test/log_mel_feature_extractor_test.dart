import 'dart:math';
import 'dart:typed_data';

import 'package:babysense_ai/services/log_mel_feature_extractor.dart';
import 'package:flutter_test/flutter_test.dart';

Int16List deterministicPcm({int seconds = 10}) {
  const sampleRate = 16000;
  final samples = Int16List(sampleRate * seconds);
  for (var index = 0; index < samples.length; index++) {
    samples[index] = (6000 * sin(index / 40.0) +
            2500 * sin(index / 7.3) +
            1200 * sin(index / 211.0))
        .round();
  }
  return samples;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LogMelFeatureExtractor', () {
    test('produces a finite tensor of the expected shape', () async {
      final extractor = await LogMelFeatureExtractor.load();
      final input = extractor.pcmToModelInput(deterministicPcm());

      expect(input.length, extractor.nMels * extractor.timeFrames * 3);

      // Several mel filters are empty at these settings and yield zero power.
      // Without the amin floor the log produced -inf and normalisation turned
      // every value into NaN, which silently fed garbage to the model.
      final hasNaN = input.any((value) => value.isNaN);
      final hasInfinite = input.any((value) => !value.isFinite);
      expect(hasNaN, isFalse, reason: 'feature tensor must not contain NaN');
      expect(hasInfinite, isFalse, reason: 'feature tensor must be finite');
    });

    test('normalises into the [0, 1] range the model was trained on', () async {
      final extractor = await LogMelFeatureExtractor.load();
      final input = extractor.pcmToModelInput(deterministicPcm());

      final minimum = input.reduce(min);
      final maximum = input.reduce(max);
      expect(minimum, greaterThanOrEqualTo(0.0));
      expect(maximum, lessThanOrEqualTo(1.0));
      // A constant tensor would mean the signal was destroyed somewhere.
      expect(maximum - minimum, greaterThan(0.5));
    });

    test('silence stays finite instead of collapsing to NaN', () async {
      final extractor = await LogMelFeatureExtractor.load();
      final input = extractor.pcmToModelInput(Int16List(16000 * 10));

      expect(input.any((value) => !value.isFinite), isFalse);
    });

    test('uses channel-last layout with identical RGB channels', () async {
      final extractor = await LogMelFeatureExtractor.load();
      final input = extractor.pcmToModelInput(deterministicPcm());

      // Training stacks the same log-mel into three channels with
      // np.stack(..., axis=-1), so on device every consecutive triplet must
      // hold one value repeated three times. A channel-first layout would
      // scramble the image the model sees.
      for (var index = 0; index < input.length; index += 3) {
        expect(input[index + 1], input[index]);
        expect(input[index + 2], input[index]);
      }
    });

    test('async extraction matches the synchronous path', () async {
      final extractor = await LogMelFeatureExtractor.load();
      final pcm = deterministicPcm();

      final synchronous = extractor.pcmToModelInput(pcm);
      final asynchronous = await extractor.pcmToModelInputAsync(pcm);

      expect(asynchronous.length, synchronous.length);
      for (var index = 0; index < synchronous.length; index += 257) {
        expect(asynchronous[index], closeTo(synchronous[index], 1e-6));
      }
    });
  });
}
