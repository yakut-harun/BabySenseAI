"""Export mel filterbank and preprocessing constants for Flutter inference."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import librosa
import numpy as np

ML_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ML_ROOT.parent
sys.path.insert(0, str(ML_ROOT))

from shared.constants import (  # noqa: E402
    HOP_LENGTH,
    MEL_FMAX,
    MEL_FMIN,
    N_FFT,
    N_MELS,
    SAMPLE_RATE_HZ,
    SPECTROGRAM_TIME_FRAMES,
)


def export_assets(output_dir: Path) -> None:
    mel_basis = librosa.filters.mel(
        sr=SAMPLE_RATE_HZ,
        n_fft=N_FFT,
        n_mels=N_MELS,
        fmin=MEL_FMIN,
        fmax=MEL_FMAX,
    )
    output_dir.mkdir(parents=True, exist_ok=True)

    config = {
        "sampleRateHz": SAMPLE_RATE_HZ,
        "nFft": N_FFT,
        "hopLength": HOP_LENGTH,
        "nMels": N_MELS,
        "timeFrames": SPECTROGRAM_TIME_FRAMES,
        "melFmin": MEL_FMIN,
        "melFmax": MEL_FMAX,
    }
    (output_dir / "preprocessing_config.json").write_text(
        json.dumps(config, indent=2),
        encoding="utf-8",
    )
    mel_list = mel_basis.astype(np.float32).tolist()
    (output_dir / "mel_basis.json").write_text(
        json.dumps(mel_list),
        encoding="utf-8",
    )
    np.save(output_dir / "mel_basis.npy", mel_basis.astype(np.float32))
    print(f"Exported preprocessing assets to {output_dir}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Export on-device preprocessing assets.")
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=REPO_ROOT / "assets" / "models",
    )
    args = parser.parse_args()
    export_assets(args.output_dir)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
