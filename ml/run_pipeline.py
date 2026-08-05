"""End-to-end ML POC pipeline runner."""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

ML_ROOT = Path(__file__).resolve().parent
PYTHON = sys.executable


def run_step(label: str, args: list[str]) -> None:
    print(f"\n=== {label} ===")
    command = [PYTHON, *args]
    subprocess.run(command, cwd=ML_ROOT, check=True)


def main() -> int:
    parser = argparse.ArgumentParser(description="Run BabySense ML POC pipeline.")
    parser.add_argument(
        "--skip-download",
        action="store_true",
        help="Skip dataset download if raw data already exists.",
    )
    parser.add_argument(
        "--skip-train",
        action="store_true",
        help="Stop after manifest validation.",
    )
    args = parser.parse_args()

    if not args.skip_download:
        run_step("Download datasets", ["scripts/download_datasets.py"])

    run_step("Audit dataset labels and provenance", ["scripts/audit_datasets.py"])
    run_step("Preprocess audio", ["scripts/preprocess.py"])
    run_step("Build manifest", ["scripts/build_manifest.py"])

    if args.skip_train:
        print("\nPipeline stopped before training (--skip-train).")
        return 0

    run_step("Train model", ["training/train.py"])
    run_step("Evaluate model", ["training/evaluate.py"])
    run_step("Export TFLite", ["training/export_tflite.py"])

    print("\nPipeline complete.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
