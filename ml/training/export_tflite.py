"""Export trained Keras model to int8 TFLite with metadata sidecar."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np
import tensorflow as tf
import yaml

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from shared.constants import ALLOWED_LABELS  # noqa: E402
from training.dataset import build_xy, load_manifest, rows_for_split  # noqa: E402
from training.features import feature_metadata  # noqa: E402
from training.train import FocalLoss  # noqa: E402


def representative_dataset(manifest_path: Path, sample_count: int):
    rows = rows_for_split(load_manifest(manifest_path), "train")

    def generator():
        taken = 0
        for row in rows:
            if taken >= sample_count:
                break
            x, _ = build_xy([row])
            yield [x.astype(np.float32)]
            taken += 1

    return generator


def export_tflite(
    config_path: Path,
    checkpoint: Path | None = None,
    *,
    allow_research_export: bool = False,
) -> Path:
    config = yaml.safe_load(config_path.read_text(encoding="utf-8"))
    checkpoint_dir = ML_ROOT / config["paths"]["checkpoint_dir"]
    export_dir = ML_ROOT / config["paths"]["export_dir"]
    export_dir.mkdir(parents=True, exist_ok=True)

    model_path = checkpoint or (checkpoint_dir / "best.keras")
    manifest_path = ML_ROOT / config["paths"]["manifest"]
    gate_path = checkpoint_dir / "deployment_gate.json"
    if not gate_path.exists():
        raise RuntimeError("Missing deployment gate. Run training/evaluate.py before export.")
    gate = json.loads(gate_path.read_text(encoding="utf-8"))
    evaluation = json.loads(
        (checkpoint_dir / "evaluation_report.json").read_text(encoding="utf-8")
    )
    if gate["status"] not in {"poc-only", "poc-research"}:
        # A blocked gate is only overridable as a deliberate, logged act. Doing it
        # automatically is how a majority-class-only model reached assets/models/.
        if not allow_research_export:
            raise RuntimeError(
                f"TFLite export blocked: {gate['reason']} "
                "Pass --allow-research-export to force a research-only build."
            )
        macro_f1 = float(evaluation.get("macroF1Covered", 0.0))
        if macro_f1 < 0.20:
            raise RuntimeError(
                f"TFLite export blocked: macro F1 {macro_f1:.3f} is below the 0.20 research floor."
            )
        print(
            f"WARNING: forcing research-only export despite gate status "
            f"'{gate['status']}' (macro F1 {macro_f1:.3f})."
        )
        gate = {
            "status": "poc-research",
            "reason": (
                "Research-only export forced with --allow-research-export for "
                "on-device integration testing. Not fit for user-facing results."
            ),
        }

    model = tf.keras.models.load_model(
        model_path,
        custom_objects={"FocalLoss": FocalLoss},
    )
    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]

    quantize = config["export"]["quantize"]
    if quantize == "int8":
        converter.representative_dataset = representative_dataset(
            manifest_path,
            config["export"]["representative_samples"],
        )
        converter.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
        converter.inference_input_type = tf.float32
        converter.inference_output_type = tf.float32
    elif quantize == "float16":
        # Near-lossless: weights stored as fp16, compute stays fp32. Used when
        # full int8 costs more macro F1 than the verification gate allows.
        converter.target_spec.supported_types = [tf.float16]
    elif quantize not in (None, "none"):
        raise ValueError(f"Unknown export.quantize value: {quantize!r}")

    tflite_model = converter.convert()
    model_version = config["model"]["name"]
    tflite_path = export_dir / f"{model_version}.tflite"
    tflite_path.write_bytes(tflite_model)

    metadata = {
        "modelVersion": model_version,
        "labels": list(ALLOWED_LABELS),
        "inputShape": config["model"]["input_shape"],
        "abstentionThreshold": evaluation["abstentionThreshold"],
        "temperature": evaluation["temperature"],
        "deploymentStatus": gate["status"],
        **feature_metadata(),
    }
    metadata_path = export_dir / f"{model_version}_metadata.json"
    metadata_path.write_text(json.dumps(metadata, indent=2), encoding="utf-8")

    print(f"TFLite model: {tflite_path} ({tflite_path.stat().st_size / 1024:.1f} KB)")
    print(f"Metadata: {metadata_path}")
    return tflite_path


def main() -> int:
    parser = argparse.ArgumentParser(description="Export TFLite model.")
    parser.add_argument(
        "--config",
        type=Path,
        default=ML_ROOT / "configs" / "baseline_v1.yaml",
    )
    parser.add_argument("--checkpoint", type=Path, default=None)
    parser.add_argument(
        "--allow-research-export",
        action="store_true",
        help="Force a research-only export even when the deployment gate blocks it.",
    )
    args = parser.parse_args()
    export_tflite(
        args.config,
        args.checkpoint,
        allow_research_export=args.allow_research_export,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
