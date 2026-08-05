"""Validation-only calibration and abstention threshold selection."""

from __future__ import annotations

import numpy as np
from scipy.optimize import minimize_scalar
from sklearn.metrics import f1_score


def softmax(logits: np.ndarray) -> np.ndarray:
    shifted = logits - np.max(logits, axis=1, keepdims=True)
    exp = np.exp(shifted)
    return exp / np.sum(exp, axis=1, keepdims=True)


def logits_from_probabilities(probabilities: np.ndarray) -> np.ndarray:
    return np.log(np.clip(probabilities, 1e-7, 1.0))


def fit_temperature(probabilities: np.ndarray, labels: np.ndarray) -> float:
    logits = logits_from_probabilities(probabilities)

    def loss(temperature: float) -> float:
        calibrated = softmax(logits / temperature)
        return float(-np.mean(np.log(calibrated[np.arange(len(labels)), labels] + 1e-7)))

    result = minimize_scalar(loss, bounds=(0.5, 5.0), method="bounded")
    return float(result.x)


def apply_temperature(probabilities: np.ndarray, temperature: float) -> np.ndarray:
    return softmax(logits_from_probabilities(probabilities) / temperature)


def select_threshold(probabilities: np.ndarray, labels: np.ndarray) -> tuple[float, dict[str, float]]:
    """Choose a validation threshold while keeping at least half the clips covered."""
    predictions = np.argmax(probabilities, axis=1)
    maximums = np.max(probabilities, axis=1)
    best: tuple[float, float, float] | None = None
    for threshold in np.arange(0.30, 0.91, 0.01):
        covered = maximums >= threshold
        coverage = float(np.mean(covered))
        if coverage < 0.50 or not np.any(covered):
            continue
        score = float(f1_score(labels[covered], predictions[covered], average="macro", zero_division=0))
        candidate = (score, coverage, float(threshold))
        if best is None or candidate > best:
            best = candidate
    if best is None:
        return 1.0, {"coverage": 0.0, "macroF1": 0.0}
    return best[2], {"coverage": best[1], "macroF1": best[0]}


def expected_calibration_error(probabilities: np.ndarray, labels: np.ndarray, bins: int = 10) -> float:
    confidence = np.max(probabilities, axis=1)
    correct = np.argmax(probabilities, axis=1) == labels
    ece = 0.0
    for lower in np.linspace(0, 1, bins, endpoint=False):
        upper = lower + 1 / bins
        mask = (confidence >= lower) & (confidence < upper)
        if np.any(mask):
            ece += float(np.mean(mask) * abs(np.mean(correct[mask]) - np.mean(confidence[mask])))
    return ece
