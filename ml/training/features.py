"""Log-Mel feature extraction aligned with on-device inference spec."""

from __future__ import annotations

from pathlib import Path

import librosa
import numpy as np
import soundfile as sf

from shared.constants import (
    FEATURE_SCHEMA_VERSION,
    HOP_LENGTH,
    MEL_FMAX,
    MEL_FMIN,
    N_FFT,
    N_MELS,
    PREPROCESSING_VERSION,
    SAMPLE_RATE_HZ,
    SPECTROGRAM_TIME_FRAMES,
)


def load_pcm16k_mono(path: Path | str) -> np.ndarray:
    samples, sample_rate = sf.read(path, dtype="float32", always_2d=False)
    if samples.ndim > 1:
        samples = np.mean(samples, axis=1)
    if sample_rate != SAMPLE_RATE_HZ:
        samples = librosa.resample(samples, orig_sr=sample_rate, target_sr=SAMPLE_RATE_HZ)
    return samples.astype(np.float32)


def pcm_to_log_mel(
    samples: np.ndarray,
    target_frames: int = SPECTROGRAM_TIME_FRAMES,
) -> np.ndarray:
    mel = librosa.feature.melspectrogram(
        y=samples,
        sr=SAMPLE_RATE_HZ,
        n_fft=N_FFT,
        hop_length=HOP_LENGTH,
        n_mels=N_MELS,
        fmin=MEL_FMIN,
        fmax=MEL_FMAX,
        power=2.0,
    )
    log_mel = librosa.power_to_db(mel, ref=np.max)
    log_mel = (log_mel - log_mel.min()) / (log_mel.max() - log_mel.min() + 1e-8)

    if log_mel.shape[1] > target_frames:
        # Phone recordings often contain silence before or after the cry, so a
        # fixed centre crop can hand the model mostly room noise. Pick the most
        # energetic contiguous window instead; the Dart extractor does the same.
        frame_energy = np.mean(log_mel, axis=0)
        scores = np.convolve(
            frame_energy,
            np.ones(target_frames, dtype=np.float64),
            mode="valid",
        )
        start = int(np.argmax(scores))
        log_mel = log_mel[:, start : start + target_frames]
    elif log_mel.shape[1] < target_frames:
        pad = target_frames - log_mel.shape[1]
        log_mel = np.pad(log_mel, ((0, 0), (0, pad)), mode="constant")

    return log_mel.astype(np.float32)


def file_to_model_input(path: Path | str, for_mobilenet: bool = True) -> np.ndarray:
    samples = load_pcm16k_mono(path)
    log_mel = pcm_to_log_mel(samples)
    if for_mobilenet:
        rgb = np.stack([log_mel] * 3, axis=-1)
        return rgb
    return log_mel[..., np.newaxis]


def feature_metadata() -> dict[str, str | int]:
    return {
        "featureSchemaVersion": FEATURE_SCHEMA_VERSION,
        "preprocessingVersion": PREPROCESSING_VERSION,
        "sampleRateHz": SAMPLE_RATE_HZ,
        "nFft": N_FFT,
        "hopLength": HOP_LENGTH,
        "nMels": N_MELS,
        "timeFrames": SPECTROGRAM_TIME_FRAMES,
    }
