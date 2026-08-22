"""Render corpus clips as 16 kHz mono int16 WAV for the Dart acoustic gate.

The gate is pure Dart and consumes exactly what the microphone hands it: 16 kHz
signed 16-bit PCM. The cached corpora are a mix of 44.1 kHz float WAV and Ogg,
so measuring the gate against real audio needs a conversion pass first.

Fixtures are written outside the repository by default -- this is a measurement
input, not something to commit.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np
import soundfile as sf

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from shared.constants import SAMPLE_RATE_HZ  # noqa: E402
from training.features import load_pcm16k_mono  # noqa: E402

SOURCES = {
    "cry": [
        "data/processed",
        "data/raw/kaggle/infant-cry-dataset/Dataset/cry",
        "data/raw/esc50_crying_baby",
    ],
    "not_cry": [
        "data/raw/kaggle/infant-cry-dataset/Dataset/not_cry",
    ],
}

AUDIO_SUFFIXES = {".wav", ".ogg", ".flac", ".mp3"}


def collect(directory: Path) -> list[Path]:
    root = ML_ROOT / directory
    if not root.is_dir():
        return []
    return sorted(
        path
        for path in root.rglob("*")
        if path.suffix.lower() in AUDIO_SUFFIXES and path.is_file()
    )


def main() -> int:
    parser = argparse.ArgumentParser(description="Export 16 kHz int16 gate fixtures.")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument(
        "--per-class",
        type=int,
        default=200,
        help="Cap per class; clips are sampled evenly across sources.",
    )
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()

    rng = np.random.default_rng(args.seed)

    for label, directories in SOURCES.items():
        paths: list[Path] = []
        for directory in directories:
            paths.extend(collect(Path(directory)))
        if not paths:
            print(f"{label}: no source audio found")
            continue

        if len(paths) > args.per_class:
            chosen = rng.choice(len(paths), size=args.per_class, replace=False)
            paths = [paths[index] for index in sorted(chosen)]

        target = args.output / label
        target.mkdir(parents=True, exist_ok=True)
        written = 0
        for path in paths:
            try:
                samples = load_pcm16k_mono(path)
            except Exception as error:  # noqa: BLE001 - report and continue
                print(f"  skipped {path.name}: {error}")
                continue
            peak = float(np.max(np.abs(samples))) if samples.size else 0.0
            if peak == 0:
                continue
            # Preserve relative level rather than normalising: the gate's whole
            # point is that it must work across recording gains, so flattening
            # every clip to full scale would hide the failure mode.
            pcm = np.clip(samples * 32767.0, -32768, 32767).astype(np.int16)
            sf.write(target / f"{path.stem}.wav", pcm, SAMPLE_RATE_HZ, subtype="PCM_16")
            written += 1
        print(f"{label}: wrote {written} clips to {target}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
