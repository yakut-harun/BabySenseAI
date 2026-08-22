"""Train, evaluate, and export the binary cry / not-cry gate.

The gate runs before the need classifier and answers a question the closed-set
softmax cannot: *is this an infant cry at all?* It consumes the identical
128x256x3 log-Mel tensor, so the device extracts features once and feeds both
interpreters.

Threshold selection is deliberately asymmetric. Rejecting a real cry costs the
parent an answer they came for, so the operating point is the strictest
threshold that still keeps ``--target-recall`` of validation cries.
"""

from __future__ import annotations

import argparse
import csv
import json
import sys
from datetime import UTC, datetime
from pathlib import Path

import numpy as np
import tensorflow as tf
from tensorflow import keras
from tensorflow.keras import layers

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from training.augmentation import augment_log_mel_rgb  # noqa: E402
from training.features import feature_metadata, file_to_model_input  # noqa: E402

LABELS = ("cry", "not_cry")
LABEL_TO_INDEX = {label: index for index, label in enumerate(LABELS)}
CRY_INDEX = LABEL_TO_INDEX["cry"]

MODEL_VERSION = "cry_gate_v1"
INPUT_SHAPE = (128, 256, 3)


def load_rows(manifest_path: Path) -> list[dict[str, str]]:
    with manifest_path.open(encoding="utf-8", newline="") as handle:
        return list(csv.DictReader(handle))


def build_xy(
    rows: list[dict[str, str]],
    *,
    augment: bool = False,
) -> tuple[np.ndarray, np.ndarray]:
    features: list[np.ndarray] = []
    labels: list[int] = []
    for row in rows:
        sample = file_to_model_input(ML_ROOT / row["file_path"])
        if augment:
            sample = augment_log_mel_rgb(sample)
        features.append(sample)
        labels.append(LABEL_TO_INDEX[row["label"]])
    return np.stack(features, axis=0), np.array(labels, dtype=np.int32)


def build_model() -> keras.Model:
    """A compact CNN trained from scratch.

    Cry-vs-not-cry is a far easier problem than the three-way need split, and a
    second MobileNetV3 would roughly double the shipped asset for no accuracy
    that this dataset can demonstrate. ~120k parameters keeps the gate cheap
    enough to run on every clip before the larger model.
    """
    inputs = keras.Input(shape=INPUT_SHAPE, name="log_mel_rgb")
    x = layers.Rescaling(scale=2.0, offset=-1.0, name="to_signed_range")(inputs)
    for filters in (16, 32, 64, 128):
        x = layers.Conv2D(filters, 3, padding="same", use_bias=False)(x)
        x = layers.BatchNormalization()(x)
        x = layers.ReLU()(x)
        x = layers.MaxPooling2D(2)(x)
    x = layers.GlobalAveragePooling2D()(x)
    x = layers.Dropout(0.3)(x)
    outputs = layers.Dense(len(LABELS), activation="softmax", name="cry_gate")(x)
    return keras.Model(inputs=inputs, outputs=outputs, name=MODEL_VERSION)


def select_threshold(
    cry_probabilities: np.ndarray,
    labels: np.ndarray,
    *,
    target_recall: float,
) -> tuple[float, dict[str, float]]:
    """Strictest threshold that still recalls ``target_recall`` of cries."""
    is_cry = labels == CRY_INDEX
    best = (0.0, {"cryRecall": 1.0, "notCryRejectionRate": 0.0})
    for threshold in np.arange(0.05, 0.96, 0.01):
        accepted = cry_probabilities >= threshold
        recall = float(np.mean(accepted[is_cry])) if np.any(is_cry) else 0.0
        if recall < target_recall:
            continue
        rejection = float(np.mean(~accepted[~is_cry])) if np.any(~is_cry) else 0.0
        best = (
            float(threshold),
            {"cryRecall": recall, "notCryRejectionRate": rejection},
        )
    return best


def evaluate_at(
    cry_probabilities: np.ndarray,
    labels: np.ndarray,
    threshold: float,
) -> dict[str, float]:
    is_cry = labels == CRY_INDEX
    accepted = cry_probabilities >= threshold
    true_positive = int(np.sum(accepted & is_cry))
    false_positive = int(np.sum(accepted & ~is_cry))
    false_negative = int(np.sum(~accepted & is_cry))
    true_negative = int(np.sum(~accepted & ~is_cry))
    return {
        "cryRecall": true_positive / max(true_positive + false_negative, 1),
        "notCryRejectionRate": true_negative / max(true_negative + false_positive, 1),
        "cryPrecision": true_positive / max(true_positive + false_positive, 1),
        "accuracy": (true_positive + true_negative) / max(len(labels), 1),
        "truePositive": true_positive,
        "falsePositive": false_positive,
        "falseNegative": false_negative,
        "trueNegative": true_negative,
    }


def export_tflite(model: keras.Model, export_dir: Path) -> Path:
    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    converter.target_spec.supported_types = [tf.float16]
    export_dir.mkdir(parents=True, exist_ok=True)
    path = export_dir / f"{MODEL_VERSION}.tflite"
    path.write_bytes(converter.convert())
    return path


def main() -> int:
    parser = argparse.ArgumentParser(description="Train the cry/not-cry gate.")
    parser.add_argument(
        "--manifest",
        type=Path,
        default=ML_ROOT / "data/manifests/cry_gate_manifest.csv",
    )
    parser.add_argument(
        "--checkpoint-dir",
        type=Path,
        default=ML_ROOT / "models/checkpoints_cry_gate",
    )
    parser.add_argument("--export-dir", type=Path, default=ML_ROOT / "models/export")
    parser.add_argument("--epochs", type=int, default=40)
    parser.add_argument("--batch-size", type=int, default=32)
    parser.add_argument("--learning-rate", type=float, default=1e-3)
    parser.add_argument("--target-recall", type=float, default=0.97)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument(
        "--reuse-checkpoint",
        action="store_true",
        help=(
            "Skip fitting and reload best.keras. Re-selecting an operating "
            "point is a decision about thresholds, not weights, and should not "
            "cost a full retrain."
        ),
    )
    args = parser.parse_args()

    np.random.seed(args.seed)
    tf.random.set_seed(args.seed)
    args.checkpoint_dir.mkdir(parents=True, exist_ok=True)

    rows = load_rows(args.manifest)
    train_rows = [row for row in rows if row["split"] == "train"]
    val_rows = [row for row in rows if row["split"] == "validation"]
    test_rows = [row for row in rows if row["split"] == "test"]

    print(f"Loading {len(rows)} clips...")
    x_val, y_val = build_xy(val_rows)
    x_test, y_test = build_xy(test_rows)
    x_train, y_train = (
        (np.empty((0, *INPUT_SHAPE), dtype=np.float32), np.empty(0, dtype=np.int32))
        if args.reuse_checkpoint
        else build_xy(train_rows)
    )

    checkpoint_path = args.checkpoint_dir / "best.keras"

    if args.reuse_checkpoint:
        print(f"Reusing checkpoint {checkpoint_path}")
        model = keras.models.load_model(checkpoint_path)
    else:
        # Negatives are outnumbered roughly 3:1; without a matching weight the
        # model reaches high accuracy by calling everything a cry, which is
        # precisely the failure the gate exists to prevent.
        counts = np.bincount(y_train, minlength=len(LABELS)).astype(np.float64)
        class_weight = {
            index: float(len(y_train) / (len(LABELS) * max(count, 1.0)))
            for index, count in enumerate(counts)
        }
        print(f"Train class counts: {dict(zip(LABELS, counts.astype(int)))}")
        print(f"Class weights: {class_weight}")

        augmented_x = np.stack(
            [augment_log_mel_rgb(sample) for sample in x_train], axis=0
        )
        x_train_full = np.concatenate([x_train, augmented_x], axis=0)
        y_train_full = np.concatenate([y_train, y_train], axis=0)
        order = np.random.permutation(len(y_train_full))
        x_train_full, y_train_full = x_train_full[order], y_train_full[order]

        model = build_model()
        model.compile(
            optimizer=keras.optimizers.Adam(args.learning_rate),
            loss=keras.losses.SparseCategoricalCrossentropy(),
            metrics=["accuracy"],
        )
        model.summary()

        model.fit(
            x_train_full,
            y_train_full,
            validation_data=(x_val, y_val),
            epochs=args.epochs,
            batch_size=args.batch_size,
            class_weight=class_weight,
            callbacks=[
                keras.callbacks.EarlyStopping(
                    monitor="val_loss",
                    patience=8,
                    restore_best_weights=True,
                ),
                keras.callbacks.ModelCheckpoint(
                    filepath=str(checkpoint_path),
                    monitor="val_loss",
                    save_best_only=True,
                ),
                keras.callbacks.ReduceLROnPlateau(
                    monitor="val_loss", factor=0.5, patience=4, min_lr=1e-5
                ),
            ],
            verbose=2,
        )

    val_cry = model.predict(x_val, verbose=0)[:, CRY_INDEX]
    threshold, val_metrics = select_threshold(
        val_cry, y_val, target_recall=args.target_recall
    )
    test_cry = model.predict(x_test, verbose=0)[:, CRY_INDEX]
    test_metrics = evaluate_at(test_cry, y_test, threshold)

    print(f"\nThreshold: {threshold:.2f}  (validation {val_metrics})")
    print(f"Test: {json.dumps(test_metrics, indent=2)}")

    # A threshold fitted on 204 validation clips does not transfer precisely, so
    # print the curve on both splits. A rejected cry costs a parent the answer
    # they opened the app for; that trade has to be made in the open.
    print("\nthreshold   val recall  val reject   test recall  test reject")
    for candidate in np.arange(0.05, 0.96, 0.05):
        validation = evaluate_at(val_cry, y_val, float(candidate))
        held_out = evaluate_at(test_cry, y_test, float(candidate))
        print(
            f"    {candidate:.2f}   "
            f"{validation['cryRecall']:10.3f}  {validation['notCryRejectionRate']:10.3f}   "
            f"{held_out['cryRecall']:11.3f}  {held_out['notCryRejectionRate']:11.3f}"
        )

    report = {
        "modelVersion": MODEL_VERSION,
        "trainedAt": datetime.now(UTC).isoformat(),
        "labels": list(LABELS),
        "trainSamples": len(train_rows),
        "validationSamples": len(val_rows),
        "testSamples": len(test_rows),
        "targetCryRecall": args.target_recall,
        "cryThreshold": threshold,
        "validationMetrics": val_metrics,
        "testMetrics": test_metrics,
        "negativeSources": ["kaggle-infant-cry-dataset/not_cry"],
        "knownGap": (
            "The only cached non-cry corpus contains environmental sounds and no "
            "adult speech, so speech rejection is not demonstrated by these "
            "metrics and is handled separately by the on-device acoustic gate."
        ),
    }
    (args.checkpoint_dir / "gate_report.json").write_text(
        json.dumps(report, indent=2), encoding="utf-8"
    )

    tflite_path = export_tflite(model, args.export_dir)
    metadata = {
        "modelVersion": MODEL_VERSION,
        "labels": list(LABELS),
        "inputShape": list(INPUT_SHAPE),
        "cryThreshold": threshold,
        "deploymentStatus": "poc-only",
        "testMetrics": test_metrics,
        **feature_metadata(),
    }
    metadata_path = args.export_dir / f"{MODEL_VERSION}_metadata.json"
    metadata_path.write_text(json.dumps(metadata, indent=2), encoding="utf-8")

    print(f"TFLite: {tflite_path} ({tflite_path.stat().st_size / 1024:.1f} KB)")
    print(f"Metadata: {metadata_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
