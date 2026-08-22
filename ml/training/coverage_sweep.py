"""Does any abstention threshold make the need classifier trustworthy?

The shipped threshold is 0.3533 over three classes. A softmax argmax can never
fall below 1/3, so that threshold abstains on nothing: the app answers every
clip it is given, and the "Emin degiliz" path the safety copy leans on is dead
code. `select_threshold` produces it because it insists on 80% coverage first
and only then looks at F1.

The question this answers is whether that floor is the problem or a symptom. If
macro F1 climbs as coverage falls, "answer rarely but well" is a real product
and the coverage floor should go. If the curve is flat, no threshold rescues the
classifier and the honest move is to stop making a three-class claim at all.

Out-of-fold probabilities come from the same grouped, stratified CV as
training/cross_validate.py, so every clip is scored by a model that never saw
that baby.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np
from sklearn.metrics import f1_score
from sklearn.model_selection import StratifiedGroupKFold

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from scripts.preprocess import has_known_baby_identity  # noqa: E402
from shared.constants import ALLOWED_LABELS, LABEL_TO_INDEX  # noqa: E402
from training.cross_validate import (  # noqa: E402
    bootstrap_ci,
    build_head,
    load_embeddings,
    load_rows,
)


def out_of_fold_probabilities(
    x: np.ndarray,
    y: np.ndarray,
    groups: np.ndarray,
    known: np.ndarray,
    *,
    folds: int,
    seed: int,
    class_count: int,
) -> np.ndarray:
    probabilities = np.full((len(y), class_count), np.nan)
    splitter = StratifiedGroupKFold(n_splits=folds, shuffle=True, random_state=seed)
    evaluable = np.flatnonzero(known)

    for train_local, test_local in splitter.split(
        x[evaluable], y[evaluable], groups[evaluable]
    ):
        test_index = evaluable[test_local]
        train_index = np.concatenate([evaluable[train_local], np.flatnonzero(~known)])
        model = build_head(seed)
        model.fit(x[train_index], y[train_index])
        probabilities[test_index] = model.predict_proba(x[test_index])
    return probabilities


def main() -> int:
    parser = argparse.ArgumentParser(description="Coverage vs quality sweep.")
    parser.add_argument(
        "--manifest", type=Path, default=ML_ROOT / "data/manifests/v1_manifest.csv"
    )
    parser.add_argument(
        "--embeddings",
        type=Path,
        default=ML_ROOT / "data/processed/yamnet_embeddings.npz",
    )
    parser.add_argument("--folds", type=int, default=5)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--binary", action="store_true")
    parser.add_argument(
        "--report", type=Path, default=ML_ROOT / "data/reports/coverage_sweep.json"
    )
    args = parser.parse_args()

    rows = load_rows(args.manifest)
    x = load_embeddings(args.embeddings, rows)
    y = np.array([LABEL_TO_INDEX[row["label"]] for row in rows], dtype=np.int32)
    groups = np.array([row["baby_id"] for row in rows])
    known = np.array([has_known_baby_identity(group) for group in groups])

    label_names = list(ALLOWED_LABELS)
    if args.binary:
        y = (y != LABEL_TO_INDEX["hunger"]).astype(np.int32)
        label_names = ["hunger", "other"]

    probabilities = out_of_fold_probabilities(
        x,
        y,
        groups,
        known,
        folds=args.folds,
        seed=args.seed,
        class_count=len(label_names),
    )
    scored = ~np.isnan(probabilities[:, 0])
    y_scored = y[scored]
    groups_scored = groups[scored]
    probabilities = probabilities[scored]
    predictions = np.argmax(probabilities, axis=1)
    confidence = np.max(probabilities, axis=1)

    labels = list(range(len(label_names)))
    print(f"scored clips: {len(y_scored)}   classes: {label_names}")
    print(f"class counts: {dict(zip(label_names, np.bincount(y_scored).tolist()))}")
    majority = float(np.mean(y_scored == np.bincount(y_scored).argmax()))
    print(f"majority-class baseline accuracy: {majority:.3f}")
    print()
    print(f"{'threshold':>10}{'coverage':>10}{'answered':>10}{'accuracy':>10}"
          f"{'macroF1':>10}   95% CI over babies")

    floor = 1.0 / len(label_names)
    curve = []
    for threshold in np.arange(floor, 0.96, 0.05):
        covered = confidence >= threshold
        answered = int(covered.sum())
        if answered < 10 or len(np.unique(y_scored[covered])) < 2:
            continue
        accuracy = float(np.mean(predictions[covered] == y_scored[covered]))
        macro = float(
            f1_score(
                y_scored[covered],
                predictions[covered],
                average="macro",
                labels=labels,
                zero_division=0,
            )
        )
        low, high = bootstrap_ci(
            y_scored[covered],
            predictions[covered],
            groups_scored[covered],
            class_count=len(label_names),
            iterations=1000,
            seed=args.seed,
        )
        curve.append(
            {
                "threshold": float(threshold),
                "coverage": float(covered.mean()),
                "answered": answered,
                "accuracy": accuracy,
                "macroF1": macro,
                "macroF1CI95": [low, high],
            }
        )
        print(
            f"{threshold:>10.3f}{covered.mean():>10.1%}{answered:>10d}"
            f"{accuracy:>10.1%}{macro:>10.3f}   {low:.3f}-{high:.3f}"
        )

    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(
        json.dumps(
            {
                "task": "hunger-vs-other" if args.binary else "3class",
                "labels": label_names,
                "scoredClips": int(len(y_scored)),
                "folds": args.folds,
                "majorityBaselineAccuracy": majority,
                "curve": curve,
            },
            indent=2,
        ),
        encoding="utf-8",
    )
    print(f"\nReport: {args.report}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
