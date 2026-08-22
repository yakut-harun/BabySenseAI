"""Baby-grouped cross-validation with bootstrap confidence intervals.

The fixed three-way split cannot support the claims made from it. After the
corpus fix the test split holds 6 discomfort and 5 fussiness clips; a single
reclassified clip moves macro F1 by several points, so "0.767 versus 0.80" is
not a comparison, it is noise. The corpus has only ~47 fussiness clips in total,
so no choice of split fixes this -- every clip has to take a turn in the
holdout.

Cross-validation here is grouped by baby and stratified by label. Clips whose
infant identity is unknown never enter an evaluation fold, only training folds:
they cannot be proven disjoint from anything, and a metric computed over them
would be unverifiable.
"""

from __future__ import annotations

import argparse
import csv
import json
import sys
from pathlib import Path

import numpy as np
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import confusion_matrix, f1_score
from sklearn.model_selection import StratifiedGroupKFold
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from scripts.preprocess import has_known_baby_identity  # noqa: E402
from shared.constants import ALLOWED_LABELS, LABEL_TO_INDEX  # noqa: E402


def load_rows(manifest: Path) -> list[dict[str, str]]:
    with manifest.open(encoding="utf-8", newline="") as handle:
        return list(csv.DictReader(handle))


def load_embeddings(path: Path, rows: list[dict[str, str]]) -> np.ndarray:
    cache = np.load(path, allow_pickle=False)
    lookup = {
        sample_id: index for index, sample_id in enumerate(cache["sample_ids"].tolist())
    }
    missing = [row["sample_id"] for row in rows if row["sample_id"] not in lookup]
    if missing:
        raise SystemExit(
            f"{len(missing)} clips have no cached embedding (first: {missing[0]}). "
            "Re-run scripts/extract_yamnet_embeddings.py after changing the manifest."
        )
    embeddings = cache["embeddings"]
    return np.stack([embeddings[lookup[row["sample_id"]]] for row in rows], axis=0)


def build_head(seed: int):
    """Regularised linear head on frozen embeddings.

    With roughly 500 clips against 2048 dimensions, anything with real capacity
    memorises the training folds. The point of this harness is to measure the
    representation, not to search architectures.
    """
    return make_pipeline(
        StandardScaler(),
        LogisticRegression(
            max_iter=2000,
            C=0.05,
            class_weight="balanced",
            random_state=seed,
        ),
    )


def bootstrap_ci(
    y_true: np.ndarray,
    y_pred: np.ndarray,
    groups: np.ndarray,
    *,
    class_count: int = len(ALLOWED_LABELS),
    iterations: int = 2000,
    seed: int = 42,
) -> tuple[float, float]:
    """Resample babies, not clips.

    Clips from one infant are not independent observations, so resampling clips
    would report a confidence interval far narrower than the evidence supports.
    """
    rng = np.random.default_rng(seed)
    unique = np.unique(groups)
    index_by_group = {group: np.flatnonzero(groups == group) for group in unique}

    scores: list[float] = []
    for _ in range(iterations):
        picked = rng.choice(unique, size=len(unique), replace=True)
        index = np.concatenate([index_by_group[group] for group in picked])
        if len(np.unique(y_true[index])) < 2:
            continue
        scores.append(
            f1_score(
                y_true[index],
                y_pred[index],
                average="macro",
                labels=list(range(class_count)),
                zero_division=0,
            )
        )
    if not scores:
        return (float("nan"), float("nan"))
    return (float(np.percentile(scores, 2.5)), float(np.percentile(scores, 97.5)))


def main() -> int:
    parser = argparse.ArgumentParser(description="Grouped CV over cached embeddings.")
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
    parser.add_argument(
        "--binary",
        action="store_true",
        help="Collapse to hunger vs rest, to see what the data supports.",
    )
    parser.add_argument("--report", type=Path, default=None)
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

    print(f"clips={len(y)}  evaluable={int(known.sum())}  "
          f"unknown-identity (train-only)={int((~known).sum())}")
    print("class counts:", dict(zip(label_names, np.bincount(y).tolist())))

    splitter = StratifiedGroupKFold(
        n_splits=args.folds, shuffle=True, random_state=args.seed
    )
    evaluable = np.flatnonzero(known)

    out_of_fold = np.full(len(y), -1, dtype=np.int32)
    fold_scores: list[float] = []

    for fold, (train_local, test_local) in enumerate(
        splitter.split(x[evaluable], y[evaluable], groups[evaluable]), start=1
    ):
        test_index = evaluable[test_local]
        # Unknown-identity clips can safely help training in every fold; they
        # are simply never scored.
        train_index = np.concatenate([evaluable[train_local], np.flatnonzero(~known)])

        model = build_head(args.seed)
        model.fit(x[train_index], y[train_index])
        predictions = model.predict(x[test_index])
        out_of_fold[test_index] = predictions

        score = f1_score(
            y[test_index],
            predictions,
            average="macro",
            labels=list(range(len(label_names))),
            zero_division=0,
        )
        fold_scores.append(float(score))
        print(f"  fold {fold}: n={len(test_index):4d}  macroF1={score:.3f}")

    scored = out_of_fold >= 0
    macro = f1_score(
        y[scored],
        out_of_fold[scored],
        average="macro",
        labels=list(range(len(label_names))),
        zero_division=0,
    )
    low, high = bootstrap_ci(
        y[scored],
        out_of_fold[scored],
        groups[scored],
        # Averaging over three labels in binary mode would count a class that
        # cannot occur as a zero and drag every resample down by a third.
        class_count=len(label_names),
        seed=args.seed,
    )
    accuracy = float(np.mean(y[scored] == out_of_fold[scored]))
    majority = float(np.mean(y[scored] == np.bincount(y[scored]).argmax()))

    print()
    print(f"out-of-fold macro F1 : {macro:.3f}  (95% CI over babies {low:.3f}-{high:.3f})")
    print(f"fold spread          : {np.mean(fold_scores):.3f} +/- {np.std(fold_scores):.3f}")
    print(f"accuracy             : {accuracy:.3f}")
    print(f"majority-class baseline accuracy: {majority:.3f}")
    print()
    print("confusion (rows = truth):")
    matrix = confusion_matrix(
        y[scored], out_of_fold[scored], labels=list(range(len(label_names)))
    )
    width = max(len(name) for name in label_names)
    print(" " * (width + 2) + "  ".join(f"{name:>{width}}" for name in label_names))
    for name, row in zip(label_names, matrix):
        print(f"{name:>{width}}  " + "  ".join(f"{value:>{width}d}" for value in row))

    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(
            json.dumps(
                {
                    "labels": label_names,
                    "clips": int(len(y)),
                    "evaluated": int(scored.sum()),
                    "folds": args.folds,
                    "macroF1": float(macro),
                    "macroF1CI95": [low, high],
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
