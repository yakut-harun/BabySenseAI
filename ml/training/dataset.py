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


def filter_rows_by_source(
    rows: list[ManifestRow],
    sources: list[str] | None,
) -> list[ManifestRow]:
    if not sources:
        return rows
    allowed = set(sources)
    return [row for row in rows if row.source in allowed]


def oversample_training_xy(
    x: np.ndarray,
    y: np.ndarray,
    *,
    target_per_class: int | None = None,
    min_per_class: int | None = None,
    augment: bool = False,
    augmentation_params: dict | None = None,
    seed: int = 42,
) -> tuple[np.ndarray, np.ndarray]:
    """Upsample minority classes without inflating already abundant labels."""
    rng = np.random.default_rng(seed)
    features: list[np.ndarray] = []
    labels: list[int] = []
    params = augmentation_params or {}

    for label_index in range(len(LABEL_TO_INDEX)):
        class_mask = y == label_index
        class_samples = x[class_mask]
        if len(class_samples) == 0:
            continue

        desired = len(class_samples)
        if min_per_class is not None:
            desired = max(desired, min_per_class)
        if target_per_class is not None:
            desired = max(desired, target_per_class)

        for sample in class_samples:
            features.append(sample)
            labels.append(label_index)

        remaining = desired - len(class_samples)
        while remaining > 0:
            pick = class_samples[rng.integers(0, len(class_samples))]
            sample = augment_log_mel_rgb(pick, **params) if augment else pick
            features.append(sample)
            labels.append(label_index)
            remaining -= 1

    order = rng.permutation(len(features))
    balanced_x = np.stack([features[index] for index in order], axis=0)
    balanced_y = np.array([labels[index] for index in order], dtype=np.int32)
    return balanced_x, balanced_y


def build_xy(
    rows: list[ManifestRow],
    *,
    augment: bool = False,
    augmentation_params: dict | None = None,
) -> tuple[np.ndarray, np.ndarray]:
    features: list[np.ndarray] = []
    labels: list[int] = []
    params = augmentation_params or {}
    for row in rows:
        path = ML_ROOT / row.file_path
        sample = file_to_model_input(path)
        if augment:
            sample = augment_log_mel_rgb(sample, **params)
        features.append(sample)
        labels.append(LABEL_TO_INDEX[row.label])
    x = np.stack(features, axis=0)
    y = np.array(labels, dtype=np.int32)
    return x, y
