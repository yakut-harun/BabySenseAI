"""Build and validate training manifest from processed clips."""

from __future__ import annotations

import argparse
import csv
import json
import random
import sys
from collections import defaultdict
from pathlib import Path

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from shared.constants import (  # noqa: E402
    ALLOWED_LABELS,
    DONATEACRY_CONSENT,
    DONATEACRY_LICENSE,
    DONATEACRY_SOURCE,
)
from preprocess import has_known_baby_identity  # noqa: E402
from validate_manifest import validate  # noqa: E402

MANIFEST_COLUMNS = [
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
    "file_path",
]


def assign_baby_splits(
    baby_labels: dict[str, set[str]], seed: int = 42
) -> dict[str, str]:
    """Deterministic baby-disjoint split with label coverage and useful holdouts.

    Clips whose infant identity is unknown are pinned to train. They cannot be
    proven disjoint from anything, so putting them in validation or test would
    make the headline metric unverifiable — the very failure the baby-disjoint
    split exists to prevent. Inside train, an unrecognised repeat costs a little
    effective sample size and nothing else.
    """
    if len(baby_labels) < 9:
        raise ValueError("At least nine distinct baby groups are required for a POC split.")

    groups = [baby_id for baby_id in baby_labels if has_known_baby_identity(baby_id)]
    unknown = [baby_id for baby_id in baby_labels if not has_known_baby_identity(baby_id)]
    if len(groups) < 9:
        raise ValueError(
            "At least nine identifiable baby groups are required for a POC split; "
            f"found {len(groups)} (plus {len(unknown)} clips of unknown identity)."
        )

    random.Random(seed).shuffle(groups)
    assignment = {baby_id: "train" for baby_id in groups + unknown}

    # Allocate per label rather than from one pool. Roughly three quarters of
    # babies contribute only 'hunger', so drawing 15% of babies at random fills
    # the holdouts with hunger and leaves the minority classes with one or two
    # clips - a test set that cannot measure the classes the model is worst at.
    used: set[str] = set()
    for label in ALLOWED_LABELS:
        contributors = [baby_id for baby_id in groups if label in baby_labels[baby_id]]
        if len(contributors) < 3:
            raise ValueError(
                f"Label '{label}' has only {len(contributors)} identifiable babies; "
                "cannot build a baby-disjoint holdout for it."
            )
        quota = max(1, round(len(contributors) * 0.15))
        for split in ("validation", "test"):
            taken = 0
            for baby_id in contributors:
                if taken >= quota:
                    break
                if baby_id in used:
                    continue
                assignment[baby_id] = split
                used.add(baby_id)
                taken += 1
            if taken == 0:
                raise ValueError(
                    f"Cannot create baby-disjoint {split} coverage for label '{label}'."
                )
    return assignment


def load_preprocess_metadata(processed_dir: Path) -> list[dict]:
    metadata_path = processed_dir / "preprocess_metadata.json"
    if not metadata_path.exists():
        raise FileNotFoundError(
            f"Missing {metadata_path}. Run: python scripts/preprocess.py"
        )
    return json.loads(metadata_path.read_text(encoding="utf-8"))


def build_rows(clips: list[dict], baby_splits: dict[str, str]) -> list[dict]:
    rows: list[dict] = []
    for clip in clips:
        rows.append(
            {
                "sample_id": clip["sample_id"],
                "baby_id": clip["baby_id"],
                "label": clip["label"],
                "split": baby_splits[clip["baby_id"]],
                "license": clip.get("license", DONATEACRY_LICENSE),
                "consent": clip.get("consent", DONATEACRY_CONSENT),
                "source": clip.get("source", DONATEACRY_SOURCE),
                "age_days": "unknown",
                "device": "crowd-smartphone",
                "noise_level": clip["noise_level"],
                "source_checksum_sha256": clip.get("source_checksum_sha256", ""),
                "file_path": clip["output_path"],
            }
        )
    return rows


def write_manifest(rows: list[dict], output_path: Path) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    with output_path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=MANIFEST_COLUMNS)
        writer.writeheader()
        writer.writerows(rows)


def summarize(rows: list[dict]) -> None:
    counts: dict[tuple[str, str], int] = defaultdict(int)
    for row in rows:
        counts[(row["split"], row["label"])] += 1
    print("Manifest summary:")
    for split in ("train", "validation", "test"):
        parts = [f"{label}={counts[(split, label)]}" for label in ALLOWED_LABELS]
        print(f"  {split}: {', '.join(parts)} ({sum(counts[(split, l)] for l in ALLOWED_LABELS)} total)")


def main() -> int:
    parser = argparse.ArgumentParser(description="Build training manifest CSV.")
    parser.add_argument(
        "--processed-dir",
        type=Path,
        default=ML_ROOT / "data" / "processed",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=ML_ROOT / "data" / "manifests" / "v1_manifest.csv",
    )
    args = parser.parse_args()

    clips = load_preprocess_metadata(args.processed_dir)
    if not clips:
        print("No processed clips found.", file=sys.stderr)
        return 1

    baby_labels: dict[str, set[str]] = defaultdict(set)
    for clip in clips:
        baby_labels[clip["baby_id"]].add(clip["label"])

    try:
        baby_splits = assign_baby_splits(baby_labels)
    except ValueError as exc:
        print(f"Manifest split failed: {exc}", file=sys.stderr)
        return 1
    rows = build_rows(clips, baby_splits)
    write_manifest(rows, args.output)

    # validate_manifest expects columns without file_path
    validation_rows = [{k: v for k, v in row.items() if k != "file_path"} for row in rows]
    temp_path = args.output.with_suffix(".validate.csv")
    with temp_path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=sorted(validation_rows[0].keys() - {"file_path"}))
        writer.writeheader()
        writer.writerows(validation_rows)

    errors = validate(temp_path)
    temp_path.unlink(missing_ok=True)

    if errors:
        print("Manifest validation failed:", file=sys.stderr)
        for error in errors:
            print(f"  ERROR: {error}", file=sys.stderr)
        return 1

    summarize(rows)
    print(f"Manifest valid: {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
