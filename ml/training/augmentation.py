"""On-the-fly spectrogram augmentation for training."""

from __future__ import annotations

import numpy as np


def augment_log_mel_rgb(
    sample: np.ndarray,
    *,
    time_shift_max: int = 12,
    noise_std: float = 0.02,
    gain_jitter: float = 0.08,
    freq_mask_max: int = 15,
    time_mask_max: int = 20,
    num_freq_masks: int = 1,
    num_time_masks: int = 1,
) -> np.ndarray:
    """Apply lightweight augmentations and SpecAugment to a log-Mel RGB tensor."""
    augmented = sample.copy()
    # Assuming input shape is [H, W, 3] where H=freq, W=time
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

    # SpecAugment: Frequency Masking
    for _ in range(num_freq_masks):
        if freq_mask_max > 0:
            f = np.random.randint(0, freq_mask_max)
            f0 = np.random.randint(0, channels.shape[0] - f)
            channels[f0 : f0 + f, :] = 0.0

    # SpecAugment: Time Masking
    for _ in range(num_time_masks):
        if time_mask_max > 0:
            t = np.random.randint(0, time_mask_max)
            t0 = np.random.randint(0, channels.shape[1] - t)
            channels[:, t0 : t0 + t] = 0.0

    augmented[..., 0] = channels
    augmented[..., 1] = channels
    augmented[..., 2] = channels
    return augmented.astype(np.float32)
