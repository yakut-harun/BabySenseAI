"""Measure the two cry gates together, as the app actually runs them.

Each gate is evaluated separately during training, but the number a parent
experiences is the combined one: a clip is analysed only if *both* the acoustic
gate and the learned gate accept it. Two gates at 96% each can reject noticeably
more than 4% between them, and only a joint measurement shows it.

Takes the per-clip CSV produced by ``dart run tool/gate_corpus_check.dart`` and
joins it against the learned gate's scores on the same files.
"""

from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

import numpy as np
from tensorflow import keras

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from training.features import file_to_model_input  # noqa: E402
from training.train_cry_gate import CRY_INDEX  # noqa: E402


def main() -> int:
    parser = argparse.ArgumentParser(description="Joint cry-gate measurement.")
    parser.add_argument("--fixtures", type=Path, required=True)
    parser.add_argument("--acoustic-csv", type=Path, required=True)
    parser.add_argument(
        "--checkpoint",
        type=Path,
        default=ML_ROOT / "models/checkpoints_cry_gate/best.keras",
    )
    parser.add_argument("--threshold", type=float, default=0.57)
    parser.add_argument(
        "--manifest",
        type=Path,
        default=ML_ROOT / "data/manifests/cry_gate_manifest.csv",
        help="Used to restrict the report to the learned gate's held-out split.",
    )
    args = parser.parse_args()

    with args.acoustic_csv.open(encoding="utf-8", newline="") as handle:
        acoustic = list(csv.DictReader(handle))

    # Most fixtures were in the learned gate's training split, which flatters it.
    # Keyed by file stem because the fixtures are re-encoded to 16 kHz WAV and
    # lose the original extension.
    split_by_stem: dict[str, str] = {}
    if args.manifest.exists():
        with args.manifest.open(encoding="utf-8", newline="") as handle:
            for row in csv.DictReader(handle):
                split_by_stem[Path(row["file_path"]).stem] = row["split"]

    model = keras.models.load_model(args.checkpoint)

    by_label: dict[str, list[tuple[bool, bool]]] = {}
    held_out: dict[str, list[tuple[bool, bool]]] = {}
    for row in acoustic:
        label = row["label"]
        path = args.fixtures / label / row["file"]
        if not path.exists():
            continue
        features = file_to_model_input(path)[np.newaxis, ...]
        cry_probability = float(model.predict(features, verbose=0)[0, CRY_INDEX])
        verdicts = (row["accepted"] == "true", cry_probability >= args.threshold)
        by_label.setdefault(label, []).append(verdicts)
        if split_by_stem.get(Path(row["file"]).stem) == "test":
            held_out.setdefault(label, []).append(verdicts)

    print(f"learned-gate threshold: {args.threshold}")
    report(by_label)

    if held_out:
        print("\n" + "=" * 60)
        print("HELD-OUT ONLY (learned gate never saw these clips)")
        print("=" * 60)
        report(held_out)
    else:
        print("\nNo held-out clips matched the manifest; numbers above are optimistic.")

    return 0


def report(by_label: dict[str, list[tuple[bool, bool]]]) -> None:
    for label, pairs in by_label.items():
        total = len(pairs)
        acoustic_ok = sum(1 for a, _ in pairs if a)
        learned_ok = sum(1 for _, m in pairs if m)
        both_ok = sum(1 for a, m in pairs if a and m)
        either_rejects = total - both_ok
        print(f"\n{label}: {total} clips")
        print(f"  acoustic accepts : {acoustic_ok / total:6.1%}")
        print(f"  learned  accepts : {learned_ok / total:6.1%}")
        print(f"  both     accept  : {both_ok / total:6.1%}")
        print(f"  rejected by either: {either_rejects / total:6.1%}")
        if label == "cry":
            print(
                "  -> a rejected cry is a parent who gets no answer; this is the "
                "cost of the gate."
            )
        else:
            print(
                "  -> 'both accept' here is the leak rate: non-cry audio that "
                "still reaches the need classifier."
            )


if __name__ == "__main__":
    raise SystemExit(main())
