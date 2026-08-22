import 'package:babysense_ai/services/tflite_cry_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('aggregateWindowVotes', () {
    test('a single window is passed through unchanged', () {
      final vote = aggregateWindowVotes([
        [0.1, 0.8, 0.1],
      ]);

      expect(vote.bestIndex, 1);
      expect(vote.probability, closeTo(0.8, 1e-9));
      expect(vote.isSplit, isFalse);
    });

    test('agreeing windows reinforce the same class', () {
      final vote = aggregateWindowVotes([
        [0.1, 0.7, 0.2],
        [0.2, 0.6, 0.2],
        [0.1, 0.8, 0.1],
      ]);

      expect(vote.bestIndex, 1);
      expect(vote.probability, closeTo(0.7, 1e-9));
      expect(vote.agreeingWindows, 3);
      expect(vote.isSplit, isFalse);
    });

    test('one confident window can carry the mean, and that counts as split',
        () {
      // Deliberate: a window the model was sure about is stronger evidence
      // than three that merely leaned, and the gate has already established
      // every one of them contains a cry. The disagreement is not swallowed
      // though — it comes back as isSplit, which costs the result a
      // confidence step.
      final vote = aggregateWindowVotes([
        [0.90, 0.05, 0.05],
        [0.30, 0.45, 0.25],
        [0.25, 0.50, 0.25],
        [0.20, 0.55, 0.25],
      ]);

      expect(vote.bestIndex, 0);
      expect(vote.agreeingWindows, 1);
      expect(vote.isSplit, isTrue);
    });

    test('a mild majority beats a single confident outlier', () {
      final vote = aggregateWindowVotes([
        [0.75, 0.15, 0.10],
        [0.20, 0.60, 0.20],
        [0.15, 0.65, 0.20],
        [0.20, 0.62, 0.18],
      ]);

      expect(vote.bestIndex, 1);
      expect(vote.agreeingWindows, 3);
      expect(vote.isSplit, isFalse);
    });

    test('a minority winner is reported as split', () {
      // Class 2 wins on the mean, but only one of three windows picked it.
      final vote = aggregateWindowVotes([
        [0.45, 0.10, 0.45],
        [0.44, 0.12, 0.44],
        [0.05, 0.05, 0.90],
      ]);

      expect(vote.bestIndex, 2);
      expect(vote.agreeingWindows, 1);
      expect(vote.isSplit, isTrue);
    });

    test('an exact half is not treated as a split', () {
      final vote = aggregateWindowVotes([
        [0.8, 0.1, 0.1],
        [0.2, 0.5, 0.3],
      ]);

      expect(vote.bestIndex, 0);
      expect(vote.agreeingWindows, 1);
      expect(vote.windowCount, 2);
      expect(vote.isSplit, isFalse);
    });

    test('the mean stays a probability distribution', () {
      final vote = aggregateWindowVotes([
        [0.1, 0.7, 0.2],
        [0.6, 0.3, 0.1],
        [0.2, 0.2, 0.6],
      ]);

      final total = vote.mean.fold<double>(0, (sum, value) => sum + value);
      expect(total, closeTo(1.0, 1e-9));
      expect(vote.mean.every((value) => value >= 0 && value <= 1), isTrue);
    });
  });
}
