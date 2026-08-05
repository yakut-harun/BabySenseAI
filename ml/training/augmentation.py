"""On-the-fly spectrogram augmentation for training."""

from __future__ import annotations

import numpy as np


def augment_log_mel_rgb(
    sample: np.ndarray,
    *,
    time_shift_max: int = 12,
    noise_std: float = 0.02,
    gain_jitter: float = 0.08,
) -> np.ndarray:
    """Apply lightweight augmentations to a log-Mel RGB tensor."""
    augmented = sample.copy()
    channels = augmented[..., 0]

    if time_shift_max > 0:
        shift = int(np.random.randint(-time_shift_max, time_shift_max + 1))
        if shift:
            channels = np.roll(channels, shift, axis=1)

    gain = 1.0 + float(np.random.uniform(-gain_jitter, gain_jitter))
    channels = np.clip(channels * gain, 0.0, 1.0)

    if noise_std > 0:
        channels = np.clip(
            channels + np.random.normal(0.0, noise_std, channels.shape),
            0.0,
            1.0,
        )

    augmented[..., 0] = channels
    augmented[..., 1] = channels
    augmented[..., 2] = channels
    return augmented.astype(np.float32)
