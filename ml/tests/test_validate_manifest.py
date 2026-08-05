import csv
import tempfile
import unittest
from pathlib import Path

from validate_manifest import REQUIRED_COLUMNS, validate


class ManifestValidationTest(unittest.TestCase):
    def write_manifest(self, rows):
        temporary = tempfile.NamedTemporaryFile(mode="w", newline="", delete=False)
        with temporary as handle:
            writer = csv.DictWriter(handle, fieldnames=sorted(REQUIRED_COLUMNS))
            writer.writeheader()
            writer.writerows(rows)
        return Path(temporary.name)

    def row(self, baby_id, label, split):
        return {
            "sample_id": f"{baby_id}-{label}-{split}",
            "baby_id": baby_id,
            "label": label,
            "split": split,
            "license": "research-approved",
            "consent": "yes",
            "source": "pilot",
            "age_days": "45",
            "device": "android",
            "noise_level": "quiet",
        }

    def test_rejects_baby_in_multiple_splits(self):
        rows = [
            self.row("baby-1", "hunger", "train"),
            self.row("baby-1", "discomfort", "test"),
        ]
        errors = validate(self.write_manifest(rows))
        self.assertTrue(any("leaks identity" in error for error in errors))


if __name__ == "__main__":
    unittest.main()
