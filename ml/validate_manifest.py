"""Validate the licensed, consented training manifest before model training.

Expected CSV fields:
sample_id,baby_id,label,split,license,consent,source,age_days,device,noise_level

This intentionally does not train on arbitrary audio. A manifest must first
demonstrate consent, permitted licensing and a baby-level train/val/test split.
"""

from __future__ import annotations

import csv
import sys
from collections import Counter, defaultdict
from pathlib import Path

REQUIRED_COLUMNS = {
    "sample_id",
    "baby_id",
    "label",
    "split",
    "license",
    "consent",
    "source",
    "age_days",
    "device",
    "noise_level",
    "source_checksum_sha256",
}
ALLOWED_LABELS = {"hunger", "discomfort", "fussiness"}
ALLOWED_SPLITS = {"train", "validation", "test"}


def validate(manifest_path: Path) -> list[str]:
    errors: list[str] = []
    babies: dict[str, set[str]] = defaultdict(set)
    counts: Counter[tuple[str, str]] = Counter()
    split_counts: Counter[str] = Counter()
    checksums: dict[str, set[str]] = defaultdict(set)

    with manifest_path.open(encoding="utf-8", newline="") as csv_file:
        reader = csv.DictReader(csv_file)
        missing = REQUIRED_COLUMNS - set(reader.fieldnames or [])
        if missing:
            return [f"Missing columns: {', '.join(sorted(missing))}"]

        for line, row in enumerate(reader, start=2):
            if row["label"] not in ALLOWED_LABELS:
                errors.append(f"Line {line}: unsupported label '{row['label']}'.")
            if row["split"] not in ALLOWED_SPLITS:
                errors.append(f"Line {line}: unsupported split '{row['split']}'.")
            if row["consent"].strip().lower() != "yes":
                errors.append(f"Line {line}: consent must be 'yes'.")
            if not row["license"].strip():
                errors.append(f"Line {line}: license is required.")
            if not row["baby_id"].strip():
                errors.append(f"Line {line}: baby_id is required for group split.")
            if len(row["source_checksum_sha256"].strip()) != 64:
                errors.append(f"Line {line}: source_checksum_sha256 must be a SHA-256 value.")

            babies[row["baby_id"]].add(row["split"])
            counts[(row["split"], row["label"])] += 1
            split_counts[row["split"]] += 1
            checksums[row["source_checksum_sha256"]].add(row["split"])

    for baby_id, splits in babies.items():
        if len(splits) > 1:
            errors.append(
                f"baby_id '{baby_id}' exists in {sorted(splits)}; this leaks identity "
                "between train/validation/test."
            )

    for split in ALLOWED_SPLITS:
        if split_counts[split] < 20:
            errors.append(
                f"Split '{split}' has only {split_counts[split]} examples; at least 20 are required."
            )
        for label in ALLOWED_LABELS:
            if counts[(split, label)] == 0:
                errors.append(f"No '{label}' example in {split} split.")
    for checksum, splits in checksums.items():
        if checksum and len(splits) > 1:
            errors.append(
                f"Audio checksum '{checksum}' exists in {sorted(splits)}; this leaks duplicate audio."
            )
    return errors


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python validate_manifest.py path/to/manifest.csv")
    findings = validate(Path(sys.argv[1]))
    if findings:
        print("\n".join(f"ERROR: {item}" for item in findings))
        raise SystemExit(1)
    print("Manifest valid: consent, licensing and baby-level split checks passed.")
