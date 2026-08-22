"""Same CV protocol as cross_validate.py, but for the fine-tuned MobileNetV3.

Frozen YAMNet embeddings with a linear head score far below the majority-class
baseline. Before concluding anything from that, the project's own model has to
face the identical protocol: mean-and-standard-deviation pooling discards
temporal fine structure, and a fine-tuned CNN over log-Mel images might recover
what the pooled embedding loses. Comparing a fine-tune against a frozen probe on
*different* splits would prove nothing either way.

This is slow -- one full training run per fold -- which is exactly why the
embedding harness exists for day-to-day iteration.
"""

from __future__ import annotations

import argparse
import csv
import json
import sys
from pathlib import Path

import numpy as np
from sklearn.metrics import confusion_matrix, f1_score
from sklearn.model_selection import StratifiedGroupKFold
from tensorflow import keras

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from scripts.preprocess import has_known_baby_identity  # noqa: E402
from shared.constants import ALLOWED_LABELS, LABEL_TO_INDEX  # noqa: E402
from training.dataset import ManifestRow, build_xy  # noqa: E402
from training.train import build_model, compile_model, set_seed  # noqa: E402


def main() -> int:
    parser = argparse.ArgumentParser(description="Grouped CV for the CNN pipeline.")
    parser.add_argument(
        "--manifest", type=Path, default=ML_ROOT / "data/manifests/v1_manifest.csv"
    )
    parser.add_argument("--folds", type=int, default=5)
    parser.add_argument("--epochs", type=int, default=18)
    parser.add_argument("--freeze-epochs", type=int, default=12)
    parser.add_argument("--batch-size", type=int, default=16)
    parser.add_argument("--learning-rate", type=float, default=5e-4)
    parser.add_argument("--fine-tune-learning-rate", type=float, default=5e-6)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument(
        "--report", type=Path, default=ML_ROOT / "data/reports/cv_cnn_3class.json"
    )
    args = parser.parse_args()

    set_seed(args.seed)

    with args.manifest.open(encoding="utf-8", newline="") as handle:
        raw = list(csv.DictReader(handle))
    rows = [
        ManifestRow(
            sample_id=row["sample_id"],
            baby_id=row["baby_id"],
            label=row["label"],
            split=row["split"],
            file_path=row["file_path"],
            source=row["source"],
            noise_level=row["noise_level"],
        )
        for row in raw
    ]

    print(f"Featurising {len(rows)} clips once...")
    x, y = build_xy(rows)
    groups = np.array([row.baby_id for row in rows])
    known = np.array([has_known_baby_identity(group) for group in groups])
    evaluable = np.flatnonzero(known)
    print(f"evaluable={len(evaluable)}  unknown-identity (train-only)={int((~known).sum())}")

    splitter = StratifiedGroupKFold(
        n_splits=args.folds, shuffle=True, random_state=args.seed
    )
    out_of_fold = np.full(len(y), -1, dtype=np.int32)
    fold_scores: list[float] = []

    for fold, (train_local, test_local) in enumerate(
        splitter.split(x[evaluable], y[evaluable], groups[evaluable]), start=1
    ):
        test_index = evaluable[test_local]
        train_index = np.concatenate([evaluable[train_local], np.flatnonzero(~known)])

        counts = np.bincount(y[train_index], minlength=len(ALLOWED_LABELS)).astype(float)
        class_weight = {
            index: float(len(train_index) / (len(ALLOWED_LABELS) * max(count, 1.0)))
            for index, count in enumerate(counts)
        }

        model, base = build_model((128, 256, 3), len(ALLOWED_LABELS), pretrained="imagenet")
        compile_model(
            model,
            learning_rate=args.learning_rate,
            loss_name="focal",
            focal_gamma=2.0,
        )
        model.fit(
            x[train_index],
            y[train_index],
            epochs=args.freeze_epochs,
            batch_size=args.batch_size,
            class_weight=class_weight,
            verbose=0,
        )
        base.trainable = True
        compile_model(
            model,
            learning_rate=args.fine_tune_learning_rate,
            loss_name="focal",
            focal_gamma=2.0,
        )
        model.fit(
            x[train_index],
            y[train_index],
            epochs=max(args.epochs - args.freeze_epochs, 1),
            batch_size=args.batch_size,
            class_weight=class_weight,
            verbose=0,
        )

        predictions = np.argmax(model.predict(x[test_index], verbose=0), axis=1)
        out_of_fold[test_index] = predictions
        score = float(
            f1_score(
                y[test_index],
                predictions,
                average="macro",
                labels=list(range(len(ALLOWED_LABELS))),
                zero_division=0,
            )
        )
        fold_scores.append(score)
        print(f"  fold {fold}: n={len(test_index):4d}  macroF1={score:.3f}", flush=True)
        keras.backend.clear_session()

    scored = out_of_fold >= 0
    macro = float(
        f1_score(
            y[scored],
            out_of_fold[scored],
            average="macro",
            labels=list(range(len(ALLOWED_LABELS))),
            zero_division=0,
        )
    )
    accuracy = float(np.mean(y[scored] == out_of_fold[scored]))
    majority = float(np.max(np.bincount(y[scored])) / int(scored.sum()))
    matrix = confusion_matrix(
        y[scored], out_of_fold[scored], labels=list(range(len(ALLOWED_LABELS)))
    )

    print()
    print(f"out-of-fold macro F1 : {macro:.3f}")
    print(f"fold spread          : {np.mean(fold_scores):.3f} +/- {np.std(fold_scores):.3f}")
    print(f"accuracy             : {accuracy:.3f}  (majority baseline {majority:.3f})")
    print("confusion (rows = truth):")
    print(matrix)

    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(
        json.dumps(
            {
                "model": "mobilenetv3_small imagenet fine-tune",
                "labels": list(ALLOWED_LABELS),
                "evaluated": int(scored.sum()),
                "folds": args.folds,
                "macroF1": macro,
                "foldScores": fold_scores,
                "accuracy": accuracy,
                "majorityBaselineAccuracy": majority,
                "confusionMatrix": matrix.tolist(),
            },
            indent=2,
        ),
        encoding="utf-8",
    )
    print(f"\nReport written to {args.report}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
