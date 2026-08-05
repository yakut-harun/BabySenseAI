from __future__ import annotations

import sys
import unittest
from pathlib import Path

import numpy as np

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from scripts.audit_datasets import audit_kaggle_binary_dataset
from scripts.build_manifest import assign_baby_splits
from training.calibration import select_threshold


class DatasetAuditTests(unittest.TestCase):
    def test_binary_cry_dataset_is_excluded_from_three_class_training(self) -> None:
        report = audit_kaggle_binary_dataset(ML_ROOT / "data" / "raw" / "kaggle" / "infant-cry-dataset")
        self.assertEqual(report["admission"], "excluded")
        self.assertIn("cry/non-cry", report["reason"])


class SplitTests(unittest.TestCase):
    def test_split_is_deterministic_disjoint_and_label_covered(self) -> None:
        labels = {
            f"baby-{index}": {"hunger", "discomfort", "fussiness"}
            for index in range(20)
        }
        first = assign_baby_splits(labels)
        second = assign_baby_splits(labels)
        self.assertEqual(first, second)
        self.assertEqual(set(first.values()), {"train", "validation", "test"})


class CalibrationTests(unittest.TestCase):
    def test_threshold_uses_validation_coverage_constraint(self) -> None:
        probabilities = np.array(
            [
                [0.80, 0.10, 0.10],
                [0.10, 0.80, 0.10],
                [0.10, 0.10, 0.80],
                [0.45, 0.40, 0.15],
                [0.40, 0.45, 0.15],
                [0.15, 0.40, 0.45],
            ]
        )
        threshold, metrics = select_threshold(probabilities, np.array([0, 1, 2, 0, 1, 2]))
        self.assertGreaterEqual(metrics["coverage"], 0.50)
        self.assertGreaterEqual(threshold, 0.30)


if __name__ == "__main__":
    unittest.main()
