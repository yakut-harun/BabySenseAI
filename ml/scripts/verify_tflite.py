"""Score the exported TFLite file on the test split.

Quantisation happens after evaluation, so the .tflite that ships in the app is
never the artefact that produced evaluation_report.json. This re-scores the
actual shipped file and fails loudly if quantisation cost too much accuracy.

The comparison is only meaningful when both numbers describe the same split.
evaluation_report.json is written by a separate run and the manifest is rebuilt
independently, so a stale report silently turns into a fabricated quantisation
delta: v9 was reported as losing 0.295 macro F1 to quantisation when the export
was in fact lossless to three decimal places, and the entire gap came from a
report computed on an older, far more balanced test split. The split is checked
before the delta is trusted.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np
import tensorflow as tf
import yaml
from sklearn.metrics import classification_report, confusion_matrix, f1_score

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from shared.constants import ALLOWED_LABELS  # noqa: E402
from training.calibration import apply_temperature  # noqa: E402
from training.dataset import build_xy, load_manifest, rows_for_split  # noqa: E402


def run(config_path: Path, tflite_path: Path | None) -> int:
    config = yaml.safe_load(config_path.read_text(encoding="utf-8"))
    checkpoint_dir = ML_ROOT / config["paths"]["checkpoint_dir"]
    export_dir = ML_ROOT / config["paths"]["export_dir"]
    model_name = config["model"]["name"]
    tflite_path = tflite_path or (export_dir / f"{model_name}.tflite")

    evaluation = json.loads(
        (checkpoint_dir / "evaluation_report.json").read_text(encoding="utf-8")
    )
    threshold = float(evaluation["abstentionThreshold"])
    temperature = float(evaluation["temperature"])

    rows = rows_for_split(load_manifest(ML_ROOT / config["paths"]["manifest"]), "test")
    x_test, y_test = build_xy(rows)

    reported_samples = int(evaluation.get("testSamples", -1))
    if reported_samples != len(rows):
        raise SystemExit(
            f"evaluation_report.json describes {reported_samples} test clips but the "
            f"manifest now has {len(rows)}. Re-run training/evaluate.py --config "
            f"{config_path.name} before verifying: comparing against a stale report "
            "reports the change of split as a quantisation loss."
        )

    # The default XNNPACK delegate refuses to prepare this int8 graph on desktop,
    # so score the plain reference kernels instead.
    interpreter = tf.lite.Interpreter(
        model_path=str(tflite_path),
        experimental_op_resolver_type=(
            tf.lite.experimental.OpResolverType.BUILTIN_WITHOUT_DEFAULT_DELEGATES
        ),
    )
    interpreter.allocate_tensors()
    input_detail = interpreter.get_input_details()[0]
    output_detail = interpreter.get_output_details()[0]

    probabilities = np.zeros((len(x_test), len(ALLOWED_LABELS)), dtype=np.float32)
    for index, sample in enumerate(x_test):
        interpreter.set_tensor(
            input_detail["index"], sample[np.newaxis].astype(np.float32)
        )
        interpreter.invoke()
        probabilities[index] = interpreter.get_tensor(output_detail["index"])[0]

    calibrated = apply_temperature(probabilities, temperature)
    predictions = np.argmax(calibrated, axis=1)
    covered = np.max(calibrated, axis=1) >= threshold

    macro_f1 = float(
        f1_score(
            y_test[covered],
            predictions[covered],
            average="macro",
            labels=list(range(len(ALLOWED_LABELS))),
            zero_division=0,
        )
    )
    accuracy = float(np.mean(predictions[covered] == y_test[covered]))

    print(f"TFLite file      : {tflite_path.name}")
    print(f"Test samples     : {len(y_test)}")
    print(f"Coverage         : {covered.mean():.2%}")
    print(f"Accuracy(covered): {accuracy:.2%}")
    print(f"Macro F1(covered): {macro_f1:.3f}")
    print(f"Keras macro F1   : {evaluation['macroF1Covered']:.3f}")
    print("\nThreshold sweep (test split only):")
    confidence = np.max(calibrated, axis=1)
    for candidate_threshold in (0.40, 0.45, 0.50, 0.55, threshold):
        candidate_covered = confidence >= candidate_threshold
        candidate_f1 = f1_score(
            y_test[candidate_covered],
            predictions[candidate_covered],
            average="macro",
            labels=list(range(len(ALLOWED_LABELS))),
            zero_division=0,
        )
        print(
            f"  {candidate_threshold:.2f}: "
            f"coverage={candidate_covered.mean():.2%}, macroF1={candidate_f1:.3f}"
        )
    print()
    print(
        classification_report(
            y_test[covered],
            predictions[covered],
            target_names=list(ALLOWED_LABELS),
            zero_division=0,
        )
    )
    print("Confusion matrix (rows = truth):")
    print(
        confusion_matrix(
            y_test[covered],
            predictions[covered],
            labels=list(range(len(ALLOWED_LABELS))),
        )
    )

    report = {
        "tfliteFile": tflite_path.name,
        "coverage": float(covered.mean()),
        "accuracyCovered": accuracy,
        "macroF1Covered": macro_f1,
        "kerasMacroF1Covered": float(evaluation["macroF1Covered"]),
        "quantisationDelta": macro_f1 - float(evaluation["macroF1Covered"]),
    }
    output = checkpoint_dir / "tflite_verification.json"
    output.write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(f"\nReport: {output}")

    drop = float(evaluation["macroF1Covered"]) - macro_f1
    if drop > 0.10:
        print(f"\nFAIL: quantisation cost {drop:.3f} macro F1.", file=sys.stderr)
        return 1

    # Passing this check means the export is faithful to the checkpoint. It says
    # nothing about whether the checkpoint is any good: on a 63-clip split with
    # 6 and 5 clips in the minority classes, macro F1 is dominated by noise.
    # training/cross_validate.py is the number to quote.
    print(
        "\nExport is faithful to the checkpoint. For model quality see "
        "training/cross_validate.py, not this split."
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify exported TFLite model.")
    parser.add_argument(
        "--config", type=Path, default=ML_ROOT / "configs" / "baseline_v8.yaml"
    )
    parser.add_argument("--tflite", type=Path, default=None)
    args = parser.parse_args()
    return run(args.config, args.tflite)


if __name__ == "__main__":
    raise SystemExit(main())
