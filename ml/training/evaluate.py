"""Evaluate trained model on baby-disjoint test split."""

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
from training.calibration import (  # noqa: E402
    apply_temperature,
    expected_calibration_error,
    fit_temperature,
    select_threshold,
)
from training.dataset import build_xy, load_manifest, rows_for_split  # noqa: E402
from training.train import FocalLoss  # noqa: E402


def evaluate(config_path: Path, checkpoint: Path | None = None) -> Path:
    config = yaml.safe_load(config_path.read_text(encoding="utf-8"))
    manifest_path = ML_ROOT / config["paths"]["manifest"]
    checkpoint_dir = ML_ROOT / config["paths"]["checkpoint_dir"]
    model_path = checkpoint or (checkpoint_dir / "best.keras")

    rows = load_manifest(manifest_path)
    validation_rows = rows_for_split(rows, "validation")
    test_rows = rows_for_split(rows, "test")
    x_validation, y_validation = build_xy(validation_rows)
    x_test, y_test = build_xy(test_rows)

    model = tf.keras.models.load_model(
        model_path,
        custom_objects={"FocalLoss": FocalLoss},
    )
    validation_probabilities = model.predict(x_validation, verbose=0)
    temperature = fit_temperature(validation_probabilities, y_validation)
    calibrated_validation = apply_temperature(validation_probabilities, temperature)
    threshold, threshold_metrics = select_threshold(calibrated_validation, y_validation)

    probabilities = apply_temperature(model.predict(x_test, verbose=0), temperature)
    predictions = np.argmax(probabilities, axis=1)
    max_prob = np.max(probabilities, axis=1)
    abstained = max_prob < threshold

    covered_mask = ~abstained
    if not np.any(covered_mask):
        macro_f1 = 0.0
        report = {}
        matrix = []
    else:
        macro_f1 = float(
            f1_score(
                y_test[covered_mask],
                predictions[covered_mask],
                average="macro",
                labels=list(range(len(ALLOWED_LABELS))),
                zero_division=0,
            )
        )

        report = classification_report(
            y_test[covered_mask],
            predictions[covered_mask],
            target_names=list(ALLOWED_LABELS),
            zero_division=0,
            output_dict=True,
        )
        matrix = confusion_matrix(
            y_test[covered_mask],
            predictions[covered_mask],
            labels=list(range(len(ALLOWED_LABELS))),
        ).tolist()

    subgroup_metrics = {}
    for field in ("source", "noise_level"):
        values = sorted({getattr(row, field) for row in test_rows})
        subgroup_metrics[field] = {}
        for value in values:
            mask = np.array([getattr(row, field) == value for row in test_rows])
            covered = mask & ~abstained
            subgroup_metrics[field][value] = {
                "samples": int(np.sum(mask)),
                "coverage": float(np.mean(~abstained[mask])),
                "macroF1Covered": (
                    float(
                        f1_score(
                            y_test[covered],
                            predictions[covered],
                            average="macro",
                            labels=list(range(len(ALLOWED_LABELS))),
                            zero_division=0,
                        )
                    )
                    if np.any(covered)
                    else 0.0
                ),
            }

    results = {
        "modelPath": str(model_path.relative_to(ML_ROOT)).replace("\\", "/"),
        "validationSamples": len(validation_rows),
        "testSamples": len(test_rows),
        "abstentionRate": float(np.mean(abstained)),
        "coverage": float(np.mean(covered_mask)),
        "abstentionThreshold": threshold,
        "temperature": temperature,
        "validationThresholdMetrics": threshold_metrics,
        "macroF1Covered": macro_f1,
        "macroF1AllSamples": float(
            f1_score(
                y_test,
                predictions,
                average="macro",
                labels=list(range(len(ALLOWED_LABELS))),
                zero_division=0,
            )
        ),
        "expectedCalibrationError": expected_calibration_error(probabilities, y_test),
        "subgroupMetrics": subgroup_metrics,
        "classificationReport": report,
        "confusionMatrix": {
            "labels": list(ALLOWED_LABELS),
            "matrix": matrix,
        },
    }

    output_path = checkpoint_dir / "evaluation_report.json"
    output_path.write_text(json.dumps(results, indent=2), encoding="utf-8")
    deployment = {
        "status": (
            "poc-only"
            if results["macroF1Covered"] >= 0.50
            else (
                "poc-research"
                if results["macroF1Covered"] >= 0.38 and results["coverage"] >= 0.45
                else "not-deployable"
            )
        ),
        "reason": (
            "Evaluation is a research POC and requires independent data, licensing, "
            "and clinical safety review before release."
            if results["macroF1Covered"] >= 0.50
            else (
                "Research-only export for on-device integration testing; macro F1 remains below the release gate."
                if results["macroF1Covered"] >= 0.38 and results["coverage"] >= 0.45
                else "Insufficient test coverage or predictive performance."
            )
        ),
    }
    (checkpoint_dir / "deployment_gate.json").write_text(
        json.dumps(deployment, indent=2), encoding="utf-8"
    )

    print(f"Test samples: {len(test_rows)}")
    print(f"Abstention rate: {results['abstentionRate']:.2%}")
    if not np.any(covered_mask):
        print("Macro F1 (non-abstained): n/a (all predictions abstained)")
    else:
        print(f"Macro F1 (covered): {macro_f1:.3f}")
    print(f"Report written to {output_path}")
    return output_path


def main() -> int:
    parser = argparse.ArgumentParser(description="Evaluate cry classifier.")
    parser.add_argument(
        "--config",
        type=Path,
        default=ML_ROOT / "configs" / "baseline_v1.yaml",
    )
    parser.add_argument(
        "--checkpoint",
        type=Path,
        default=None,
    )
    args = parser.parse_args()
    evaluate(args.config, args.checkpoint)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
