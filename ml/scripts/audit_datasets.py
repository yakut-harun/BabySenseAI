"""Audit raw datasets before they are admitted to the training manifest."""

from __future__ import annotations

import argparse
import csv
import json
from collections import Counter
from datetime import UTC, datetime
from pathlib import Path

ML_ROOT = Path(__file__).resolve().parents[1]
AUDIO_EXTENSIONS = {".wav", ".ogg", ".mp3", ".flac", ".m4a", ".caf"}


def count_audio(root: Path) -> int:
    return sum(
        1 for path in root.rglob("*") if path.is_file() and path.suffix.lower() in AUDIO_EXTENSIONS
    )


def audit_kaggle_binary_dataset(root: Path) -> dict:
    csv_path = root / "Dataset" / "data.csv"
    if not csv_path.exists():
        return {
            "id": "kaggle-infant-cry-dataset",
            "status": "missing-metadata",
            "admission": "excluded",
            "reason": "Expected Dataset/data.csv was not found.",
        }

    labels = Counter()
    with csv_path.open(encoding="utf-8", newline="") as handle:
        for row in csv.DictReader(handle):
            labels[row.get("is_cry", "").strip().lower()] += 1
    return {
        "id": "kaggle-infant-cry-dataset",
        "status": "audited",
        "audioFiles": count_audio(root),
        "sourceLabels": dict(labels),
        "admission": "excluded",
        "reason": (
            "Dataset only labels cry/non-cry; it cannot be mapped to hunger, "
            "discomfort, or fussiness without inventing labels."
        ),
        "allowedUse": "future cry-activity quality gate evaluation only",
    }


def audit_unmapped_audio_dataset(dataset_id: str, root: Path) -> dict:
    audio_files = count_audio(root) if root.exists() else 0
    return {
        "id": dataset_id,
        "status": "audited" if root.exists() else "missing",
        "audioFiles": audio_files,
        "admission": "excluded",
        "reason": (
            "No verified source-label mapping and provenance manifest were found. "
            "The dataset is not admitted to three-class training."
        ),
    }


def audit(raw_dir: Path) -> dict:
    kaggle_root = raw_dir / "kaggle"
    datasets = [
        audit_unmapped_audio_dataset(
            "kaggle-infant-cry-audio-corpus",
            kaggle_root / "infant-cry-audio-corpus",
        ),
        audit_kaggle_binary_dataset(kaggle_root / "infant-cry-dataset"),
    ]
    return {
        "generatedAt": datetime.now(UTC).isoformat(),
        "trainingLabels": ["hunger", "discomfort", "fussiness"],
        "datasets": datasets,
        "admittedDatasetIds": [],
        "warning": "Excluded datasets are never silently added to the training manifest.",
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Audit raw data labels and provenance.")
    parser.add_argument("--raw-dir", type=Path, default=ML_ROOT / "data" / "raw")
    parser.add_argument(
        "--output",
        type=Path,
        default=ML_ROOT / "data" / "reports" / "dataset_audit.json",
    )
    args = parser.parse_args()
    report = audit(args.raw_dir)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(f"Dataset audit written to {args.output}")
    for dataset in report["datasets"]:
        print(f"{dataset['id']}: {dataset['admission']} ({dataset['reason']})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
