import 'dart:math';
import 'dart:typed_data';

import 'package:babysense_ai/services/log_mel_feature_extractor.dart';
import 'package:flutter_test/flutter_test.dart';

/// A clip whose energy is concentrated in one place, so the most energetic
/// window is unambiguous and the other windows really do see something else.
Int16List burstPcm({
  int seconds = 10,
  double burstStartSeconds = 6.0,
  double burstLengthSeconds = 2.0,
}) {
  const sampleRate = 16000;
  final samples = Int16List(sampleRate * seconds);
  final burstStart = (burstStartSeconds * sampleRate).round();
  final burstEnd = burstStart + (burstLengthSeconds * sampleRate).round();
  for (var index = 0; index < samples.length; index++) {
    final quiet = 200 * sin(index / 53.0);
    final loud = index >= burstStart && index < burstEnd
        ? 9000 * sin(index / 31.0) + 3000 * sin(index / 6.1)
        : 0.0;
    samples[index] = (quiet + loud).round().clamp(-32768, 32767);
  }
  return samples;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LogMelFeatureExtractor windows', () {
    test('first window is exactly what single-window extraction returns',
        () async {
      final extractor = await LogMelFeatureExtractor.load();
      final pcm = burstPcm();

      final single = extractor.pcmToModelInput(pcm);
      final windows = await extractor.pcmToModelWindowsAsync(pcm);

      expect(windows, isNotEmpty);
      expect(windows.first.length, single.length);
      for (var index = 0; index < single.length; index += 257) {
        expect(
          windows.first[index],
          closeTo(single[index], 1e-6),
          reason: 'window 0 must stay the decision the single-window path made',
        );
      }
    });

    test('a ten second clip yields several distinct windows', () async {
      final extractor = await LogMelFeatureExtractor.load();

      final windows = await extractor.pcmToModelWindowsAsync(burstPcm());

      expect(windows.length, greaterThan(1));
      expect(windows.length, lessThanOrEqualTo(LogMelFeatureExtractor.defaultWindowCount));
      for (final window in windows) {
        expect(window.length, extractor.nMels * extractor.timeFrames * 3);
        expect(window.any((value) => !value.isFinite), isFalse);
        expect(window.reduce(min), greaterThanOrEqualTo(0.0));
        expect(window.reduce(max), lessThanOrEqualTo(1.0));
      }

      // Windows that overlap heavily would cast what is effectively the same
      // vote twice, so every pair must actually differ.
      for (var left = 0; left < windows.length; left++) {
        for (var right = left + 1; right < windows.length; right++) {
          var difference = 0.0;
          for (var index = 0; index < windows[left].length; index += 31) {
            difference += (windows[left][index] - windows[right][index]).abs();
          }
          expect(difference, greaterThan(0.0),
              reason: 'window $left and window $right are identical');
        }
      }
    });

    test('a clip shorter than one window produces a single window', () async {
      final extractor = await LogMelFeatureExtractor.load();
      // 2.56 s is exactly one window; 1.5 s cannot fill one.
      final windows =
          await extractor.pcmToModelWindowsAsync(burstPcm(seconds: 1));

      expect(windows, hasLength(1));
      expect(windows.single.any((value) => !value.isFinite), isFalse);
    });

    test('maxWindows of one reproduces the legacy single-window tensor',
        () async {
      final extractor = await LogMelFeatureExtractor.load();
      final pcm = burstPcm();

      final windows =
          await extractor.pcmToModelWindowsAsync(pcm, maxWindows: 1);
      final single = await extractor.pcmToModelInputAsync(pcm);

      expect(windows, hasLength(1));
      for (var index = 0; index < single.length; index += 257) {
        expect(windows.single[index], closeTo(single[index], 1e-6));
      }
    });

    test('the loudest window is the one holding the burst', () async {
      final extractor = await LogMelFeatureExtractor.load();
      final windows = await extractor.pcmToModelWindowsAsync(
        burstPcm(burstStartSeconds: 6.0),
      );

      double meanOf(Float32List window) =>
          window.fold<double>(0, (sum, value) => sum + value) / window.length;

      final primaryMean = meanOf(windows.first);
      for (final other in windows.skip(1)) {
        expect(
          primaryMean,
          greaterThan(meanOf(other)),
          reason: 'window 0 must be the most energetic one',
        );
      }
    });
  });
}
