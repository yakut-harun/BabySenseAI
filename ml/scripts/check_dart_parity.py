"""Compare the Dart on-device log-Mel path against the Python training path.

The Flutter extractor reimplements librosa in Dart. Any drift between the two is
training-serving skew: the model would score well offline and worse on device.
This script mirrors the Dart arithmetic in NumPy so the gap can be measured.
"""

from __future__ import annotations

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
from training.features import pcm_to_log_mel  # noqa: E402


def deterministic_pcm(seconds: int = 10) -> np.ndarray:
    """A fixed int16 signal both runtimes can reproduce exactly.

    An amplitude envelope simulates a cry burst between 2s and 6s so the
    active-window crop has an unambiguous best window; a flat signal would
    make the argmax tie-break on numeric noise and hide real skew.
    """
    count = SAMPLE_RATE_HZ * seconds
    index = np.arange(count, dtype=np.float64)
    value = (
        6000.0 * np.sin(index / 40.0)
        + 2500.0 * np.sin(index / 7.3)
        + 1200.0 * np.sin(index / 211.0)
    )
    envelope = np.full(count, 0.08, dtype=np.float64)
    burst_start = 2 * SAMPLE_RATE_HZ
    burst_end = 6 * SAMPLE_RATE_HZ
    envelope[burst_start:burst_end] = 1.0
    return np.round(value * envelope).astype(np.int16)


def dart_log_mel(
    pcm: np.ndarray,
    *,
    amin_floor: bool,
    top_db: float | None,
    center: bool,
    periodic_hann: bool,
) -> np.ndarray:
    """Reproduce lib/services/log_mel_feature_extractor.dart in NumPy."""
    samples = pcm.astype(np.float64) / 32768.0

    mel_basis = librosa.filters.mel(
        sr=SAMPLE_RATE_HZ, n_fft=N_FFT, n_mels=N_MELS, fmin=MEL_FMIN, fmax=MEL_FMAX
    ).astype(np.float64)

    if center:
        frame_count = max(1, 1 + len(samples) // HOP_LENGTH)
        framed = np.pad(samples, (N_FFT // 2, N_FFT // 2), mode="reflect")
    else:
        frame_count = max(1, 1 + (len(samples) - N_FFT) // HOP_LENGTH)
        framed = samples

    divisor = N_FFT if periodic_hann else N_FFT - 1
    window = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(N_FFT) / divisor)

    power = np.empty((N_MELS, frame_count), dtype=np.float64)
    for frame in range(frame_count):
        start = frame * HOP_LENGTH
        chunk = framed[start : start + N_FFT]
        if len(chunk) < N_FFT:
            chunk = np.pad(chunk, (0, N_FFT - len(chunk)))
        spectrum = np.fft.rfft(chunk * window)
        power[:, frame] = mel_basis @ (spectrum.real**2 + spectrum.imag**2)

    reference = max(power.max(), 1e-10)
    values = np.maximum(power, 1e-10) if amin_floor else power
    with np.errstate(divide="ignore"):
        log_mel = 10.0 * np.log10(values / reference)
    if top_db is not None:
        log_mel = np.maximum(log_mel, log_mel.max() - top_db)

    log_mel = (log_mel - log_mel.min()) / (log_mel.max() - log_mel.min() + 1e-8)
    return fit_frames(log_mel)


def fit_frames(log_mel: np.ndarray, target: int = SPECTROGRAM_TIME_FRAMES) -> np.ndarray:
    if log_mel.shape[1] > target:
        frame_energy = np.mean(log_mel, axis=0)
        scores = np.convolve(
            frame_energy,
            np.ones(target, dtype=np.float64),
            mode="valid",
        )
        start = int(np.argmax(scores))
        return log_mel[:, start : start + target]
    if log_mel.shape[1] < target:
        return np.pad(log_mel, ((0, 0), (0, target - log_mel.shape[1])))
    return log_mel


def compare(name: str, reference: np.ndarray, candidate: np.ndarray) -> dict:
    difference = np.abs(reference - candidate)
    correlation = float(
        np.corrcoef(reference.reshape(-1), candidate.reshape(-1))[0, 1]
    )
    result = {
        "variant": name,
        "meanAbsDiff": float(difference.mean()),
        "maxAbsDiff": float(difference.max()),
        "correlation": correlation,
    }
    print(
        f"{name:<28} mean|d|={result['meanAbsDiff']:.4f} "
        f"max|d|={result['maxAbsDiff']:.4f} corr={correlation:.4f}"
    )
    return result


def main() -> int:
    pcm = deterministic_pcm()
    python_features = pcm_to_log_mel(pcm.astype(np.float32) / 32768.0)

    print(f"Python reference frames: {python_features.shape}")
    print()

    results = [
        compare(
            "before fixes",
            python_features,
            dart_log_mel(
                pcm,
                amin_floor=False,
                top_db=None,
                center=False,
                periodic_hann=False,
            ),
        ),
        compare(
            "+ amin floor",
            python_features,
            dart_log_mel(
                pcm,
                amin_floor=True,
                top_db=None,
                center=False,
                periodic_hann=False,
            ),
        ),
        compare(
            "+ top_db=80",
            python_features,
            dart_log_mel(
                pcm,
                amin_floor=True,
                top_db=80.0,
                center=False,
                periodic_hann=False,
            ),
        ),
        compare(
            "+ periodic hann + center",
            python_features,
            dart_log_mel(
                pcm,
                amin_floor=True,
                top_db=80.0,
                center=True,
                periodic_hann=True,
            ),
        ),
    ]

    output = REPO_ROOT / "ml" / "data" / "reports" / "dart_parity.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(results, indent=2), encoding="utf-8")
    print(f"\nReport: {output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
