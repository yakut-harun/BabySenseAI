from __future__ import annotations

import math
import sys
import unittest
from pathlib import Path

import numpy as np

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from scripts.eval_gate_in_the_wild import mix_at_snr, wilson_interval


class WilsonIntervalTests(unittest.TestCase):
    def test_a_perfect_score_does_not_claim_certainty(self) -> None:
        """49/49 is the gate's measured specificity; it is not 1.00 with no doubt."""
        low, high = wilson_interval(49, 49)

        self.assertAlmostEqual(high, 1.0)
        self.assertLess(low, 0.95)
        self.assertGreater(low, 0.9)

    def test_the_interval_narrows_as_the_sample_grows(self) -> None:
        narrow_low, _ = wilson_interval(4900, 4900)
        wide_low, _ = wilson_interval(49, 49)

        self.assertGreater(narrow_low, wide_low)

    def test_no_trials_means_no_information(self) -> None:
        self.assertEqual(wilson_interval(0, 0), (0.0, 1.0))


class MixAtSnrTests(unittest.TestCase):
    def setUp(self) -> None:
        rng = np.random.default_rng(1)
        self.signal = rng.normal(0, 0.05, 16000).astype(np.float32)
        self.noise = rng.normal(0, 0.05, 4000).astype(np.float32)

    def test_the_mixture_hits_the_requested_ratio(self) -> None:
        for snr_db in (20.0, 0.0, -5.0):
            mixed = mix_at_snr(self.signal, self.noise, snr_db)
            added = mixed - self.signal
            measured = 10 * math.log10(
                float(np.mean(self.signal**2)) / float(np.mean(added**2))
            )

            self.assertAlmostEqual(measured, snr_db, places=4, msg=f"at {snr_db} dB")

    def test_the_mixture_keeps_the_signal_length(self) -> None:
        """The feature extractor must see the window length it would on device."""
        short = mix_at_snr(self.signal, self.noise, 0.0)
        long_noise = np.tile(self.noise, 10)

        self.assertEqual(short.size, self.signal.size)
        self.assertEqual(mix_at_snr(self.signal, long_noise, 0.0).size, self.signal.size)

    def test_a_clipping_mixture_is_scaled_rather_than_wrapped(self) -> None:
        loud = np.full(16000, 0.9, dtype=np.float32)

        mixed = mix_at_snr(loud, np.full(16000, 0.9, dtype=np.float32), 0.0)

        self.assertLessEqual(float(np.max(np.abs(mixed))), 1.0)

    def test_silence_cannot_define_a_ratio_so_the_signal_passes_through(self) -> None:
        silent = np.zeros(4000, dtype=np.float32)

        np.testing.assert_array_equal(mix_at_snr(self.signal, silent, 0.0), self.signal)
        np.testing.assert_array_equal(
            mix_at_snr(self.signal, np.array([], dtype=np.float32), 0.0), self.signal
        )


if __name__ == "__main__":
    unittest.main()
