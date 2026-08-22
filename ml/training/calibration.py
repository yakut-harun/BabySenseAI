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


def select_threshold(
    probabilities: np.ndarray,
    labels: np.ndarray,
    min_coverage: float = 0.80,
    f1_tolerance: float = 0.01,
) -> tuple[float, dict[str, float]]:
    """Choose an abstention threshold that balances accuracy against coverage.

    Maximising covered F1 alone pushes the threshold up until only easy clips
    remain, so the app answers "not sure" far too often. Instead, among the
    thresholds that keep at least ``min_coverage`` of the validation clips,
    find the best F1 and then take the *lowest* threshold whose F1 is within
    ``f1_tolerance`` of it. If nothing satisfies the coverage floor, fall back
    to the 50% floor used previously.

    The sweep starts strictly above ``1 / num_classes``. A softmax over K
    classes can never put less than 1/K on its argmax, so any threshold at or
    below that is unreachable and abstention silently becomes dead code -- which
    is exactly how v9 shipped with abstentionThreshold 0.30 over three classes
    and a measured abstention rate of 0.0.
    """
    predictions = np.argmax(probabilities, axis=1)
    maximums = np.max(probabilities, axis=1)
    num_classes = probabilities.shape[1]
    sweep_start = 1.0 / num_classes + 0.02

    def candidates(coverage_floor: float) -> list[tuple[float, float, float]]:
        found = []
        for threshold in np.arange(sweep_start, 0.96, 0.01):
            covered = maximums >= threshold
            coverage = float(np.mean(covered))
            if coverage < coverage_floor or not np.any(covered):
                continue
            score = float(
                f1_score(labels[covered], predictions[covered], average="macro", zero_division=0)
            )
            found.append((float(threshold), score, coverage))
        return found

    options = candidates(min_coverage) or candidates(0.50)
    if not options:
        return 1.0, {"coverage": 0.0, "macroF1": 0.0}

    best_f1 = max(score for _, score, _ in options)
    for threshold, score, coverage in options:  # ascending threshold order
        if score >= best_f1 - f1_tolerance:
            return threshold, {"coverage": coverage, "macroF1": score}
    threshold, score, coverage = options[0]
    return threshold, {"coverage": coverage, "macroF1": score}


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
