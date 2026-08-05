"""Manifest-backed dataset helpers for Keras training."""

from __future__ import annotations

import csv
from dataclasses import dataclass
from pathlib import Path

import numpy as np

from shared.constants import LABEL_TO_INDEX
from training.augmentation import augment_log_mel_rgb
from training.features import file_to_model_input

ML_ROOT = Path(__file__).resolve().parents[1]


@dataclass(frozen=True)
class ManifestRow:
    sample_id: str
    baby_id: str
    label: str
    split: str
    file_path: str
    source: str
    noise_level: str


def load_manifest(manifest_path: Path) -> list[ManifestRow]:
    rows: list[ManifestRow] = []
    with manifest_path.open(encoding="utf-8", newline="") as handle:
        reader = csv.DictReader(handle)
        for row in reader:
            rows.append(
                ManifestRow(
                    sample_id=row["sample_id"],
                    baby_id=row["baby_id"],
                    label=row["label"],
                    split=row["split"],
                    file_path=row["file_path"],
                    source=row["source"],
                    noise_level=row["noise_level"],
                )
            )
    return rows


def rows_for_split(rows: list[ManifestRow], split: str) -> list[ManifestRow]:
    return [row for row in rows if row.split == split]


def build_xy(
    rows: list[ManifestRow],
    *,
    augment: bool = False,
) -> tuple[np.ndarray, np.ndarray]:
    features: list[np.ndarray] = []
    labels: list[int] = []
    for row in rows:
        path = ML_ROOT / row.file_path
        sample = file_to_model_input(path)
        if augment:
            sample = augment_log_mel_rgb(sample)
        features.append(sample)
        labels.append(LABEL_TO_INDEX[row.label])
    x = np.stack(features, axis=0)
    y = np.array(labels, dtype=np.int32)
    return x, y
