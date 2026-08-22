"""Build the cry / not-cry manifest used by the open-set gate.

The need classifier is a closed-set softmax over three cry types, so it assigns
one of them to *any* audio -- adult speech, a television, silence. This manifest
backs the binary gate that runs before it and decides whether the clip is an
infant cry at all.

Positives come from every cry corpus in the repository, including the exact
clips the need classifier was trained on: a gate that rejects those would break
the feature it protects. Negatives come from the Kaggle infant-cry-dataset
``not_cry`` folder, which is the only non-cry audio cached here.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import sys
from pathlib import Path

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from training.dataset import load_manifest  # noqa: E402

KAGGLE_CRY_DIR = Path("data/raw/kaggle/infant-cry-dataset/Dataset/cry")
KAGGLE_NOT_CRY_DIR = Path("data/raw/kaggle/infant-cry-dataset/Dataset/not_cry")
ESC50_CRY_DIR = Path("data/raw/esc50_crying_baby")
NEED_MANIFEST = Path("data/manifests/v1_manifest.csv")

OUTPUT = Path("data/manifests/cry_gate_manifest.csv")

FIELDS = ("sample_id", "group_id", "label", "split", "file_path", "source")


def stable_split(key: str, *, validation: float = 0.15, test: float = 0.15) -> str:
    """Deterministic split from a hash of the grouping key.

    Hashing the group rather than shuffling row order keeps the split stable when
    clips are added, and keeps every clip of one baby on a single side.
    """
    digest = hashlib.sha256(key.encode("utf-8")).digest()
    position = int.from_bytes(digest[:8], "big") / float(1 << 64)
    if position < test:
        return "test"
    if position < test + validation:
        return "validation"
    return "train"


def audio_files(directory: Path) -> list[Path]:
    if not (ML_ROOT / directory).is_dir():
        return []
    return sorted(
        path
        for path in (ML_ROOT / directory).iterdir()
        if path.suffix.lower() in {".wav", ".ogg", ".flac", ".mp3"}
    )


def build_rows() -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []

    # Positives: the corpora the need classifier itself uses. Grouped by baby so a
    # single infant never straddles the split.
    for row in load_manifest(ML_ROOT / NEED_MANIFEST):
        rows.append(
            {
                "sample_id": row.sample_id,
                "group_id": row.baby_id,
                "label": "cry",
                "split": stable_split(f"need:{row.baby_id}"),
                "file_path": row.file_path,
                "source": row.source,
            }
        )

    for path in audio_files(KAGGLE_CRY_DIR):
        rows.append(
            {
                "sample_id": f"kaggle-cry-{path.stem}",
                "group_id": f"kaggle-cry-{path.stem}",
                "label": "cry",
                "split": stable_split(f"kaggle-cry:{path.stem}"),
                "file_path": (KAGGLE_CRY_DIR / path.name).as_posix(),
                "source": "kaggle-infant-cry-dataset",
            }
        )

    # ESC-50 clip ids look like ``1-187207-A-20``; the middle field is the source
    # recording, so clips cut from one recording share a group.
    for path in audio_files(ESC50_CRY_DIR):
        parts = path.stem.split("-")
        recording = parts[1] if len(parts) > 1 else path.stem
        rows.append(
            {
                "sample_id": f"esc50-{path.stem}",
                "group_id": f"esc50-{recording}",
                "label": "cry",
                "split": stable_split(f"esc50:{recording}"),
                "file_path": (ESC50_CRY_DIR / path.name).as_posix(),
                "source": "esc50-crying-baby",
            }
        )

    for path in audio_files(KAGGLE_NOT_CRY_DIR):
        rows.append(
            {
                "sample_id": f"kaggle-notcry-{path.stem}",
                "group_id": f"kaggle-notcry-{path.stem}",
                "label": "not_cry",
                "split": stable_split(f"kaggle-notcry:{path.stem}"),
                "file_path": (KAGGLE_NOT_CRY_DIR / path.name).as_posix(),
                "source": "kaggle-infant-cry-dataset",
            }
        )

    return rows


def main() -> int:
    parser = argparse.ArgumentParser(description="Build the cry/not-cry gate manifest.")
    parser.add_argument("--output", type=Path, default=ML_ROOT / OUTPUT)
    args = parser.parse_args()

    rows = build_rows()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)

    counts: dict[tuple[str, str], int] = {}
    for row in rows:
        key = (row["split"], row["label"])
        counts[key] = counts.get(key, 0) + 1
    for split in ("train", "validation", "test"):
        cry = counts.get((split, "cry"), 0)
        not_cry = counts.get((split, "not_cry"), 0)
        print(f"{split:<11} cry={cry:<5} not_cry={not_cry}")
    print(f"Manifest written to {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
