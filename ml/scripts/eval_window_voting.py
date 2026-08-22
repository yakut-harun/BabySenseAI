"""Compare single-window inference against multi-window voting.

The app records ten seconds but the model only consumes 2.56 of them, so the
Dart pipeline now scores several windows of one clip and averages the
calibrated distributions. That is a change to the shipped decision rule, and a
decision rule that has not been measured is a guess.

This scores the *exported* int8 TFLite file on the baby-disjoint test split
twice: once on the most energetic window alone (what the app did before) and
once on the same windowing and averaging rule the Dart code implements. It
reimplements the window selection rather than importing it, so a divergence
between Dart and Python shows up as a difference in the numbers instead of
being hidden by shared code.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import librosa
import numpy as np
import tensorflow as tf
import yaml
from sklearn.metrics import classification_report, f1_score

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from shared.constants import (  # noqa: E402
    ALLOWED_LABELS,
    HOP_LENGTH,
    LABEL_TO_INDEX,
    MEL_FMAX,
    MEL_FMIN,
    N_FFT,
    N_MELS,
    SAMPLE_RATE_HZ,
    SPECTROGRAM_TIME_FRAMES,
)
from training.calibration import apply_temperature  # noqa: E402
from training.dataset import load_manifest, rows_for_split  # noqa: E402
from training.features import load_pcm16k_mono  # noqa: E402

DEFAULT_WINDOW_COUNT = 5


def normalised_log_mel(path: Path) -> np.ndarray:
    """Whole-clip log-mel, min-max normalised exactly as features.py does it.

    Normalisation deliberately runs over the entire clip before any window is
    cut, which is what lets several windows be sliced from one spectrogram
    without leaving the distribution the model was trained on.
    """
    samples = load_pcm16k_mono(path)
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
    return (log_mel - log_mel.min()) / (log_mel.max() - log_mel.min() + 1e-8)


def window_starts(log_mel: np.ndarray, max_windows: int) -> list[int]:
    """Mirror of _windowStarts in lib/services/log_mel_feature_extractor.dart."""
    frame_count = log_mel.shape[1]
    last_start = frame_count - SPECTROGRAM_TIME_FRAMES
    if last_start <= 0:
        return [0]

    frame_energy = np.mean(log_mel, axis=0)
    scores = np.convolve(
        frame_energy,
        np.ones(SPECTROGRAM_TIME_FRAMES, dtype=np.float64),
        mode="valid",
    )
    starts = [int(np.argmax(scores))]
    if max_windows <= 1:
        return starts

    min_separation = SPECTROGRAM_TIME_FRAMES // 2
    for index in range(max_windows):
        candidate = round(last_start * index / (max_windows - 1))
        if any(abs(existing - candidate) < min_separation for existing in starts):
            continue
        starts.append(candidate)
        if len(starts) >= max_windows:
            break
    return starts


def windows_for(log_mel: np.ndarray, max_windows: int) -> np.ndarray:
    frame_count = log_mel.shape[1]
    tensors = []
    for start in window_starts(log_mel, max_windows):
        window = log_mel[:, start : start + SPECTROGRAM_TIME_FRAMES]
        if window.shape[1] < SPECTROGRAM_TIME_FRAMES:
            window = np.pad(
                window,
                ((0, 0), (0, SPECTROGRAM_TIME_FRAMES - window.shape[1])),
                mode="constant",
            )
        tensors.append(np.stack([window] * 3, axis=-1).astype(np.float32))
    assert frame_count > 0
    return np.stack(tensors)


class TfliteScorer:
    def __init__(self, path: Path) -> None:
        # The default XNNPACK delegate refuses to prepare these int8 graphs on
        # desktop, matching scripts/verify_tflite.py.
        self._interpreter = tf.lite.Interpreter(
            model_path=str(path),
            experimental_op_resolver_type=(
                tf.lite.experimental.OpResolverType.BUILTIN_WITHOUT_DEFAULT_DELEGATES
            ),
        )
        self._interpreter.allocate_tensors()
        self._input = self._interpreter.get_input_details()[0]
        self._output = self._interpreter.get_output_details()[0]

    def __call__(self, tensor: np.ndarray) -> np.ndarray:
        self._interpreter.set_tensor(
            self._input["index"], tensor[np.newaxis].astype(np.float32)
        )
        self._interpreter.invoke()
        return self._interpreter.get_tensor(self._output["index"])[0].copy()


def metrics_for(
    truth: np.ndarray,
    predictions: np.ndarray,
    confidence: np.ndarray,
    threshold: float,
) -> dict:
    covered = confidence >= threshold
    if not np.any(covered):
        return {"coverage": 0.0, "accuracyCovered": 0.0, "macroF1Covered": 0.0}
    return {
        "coverage": float(covered.mean()),
        "accuracyCovered": float(
            np.mean(predictions[covered] == truth[covered])
        ),
        "macroF1Covered": float(
            f1_score(
                truth[covered],
                predictions[covered],
                average="macro",
                labels=list(range(len(ALLOWED_LABELS))),
                zero_division=0,
            )
        ),
        "report": classification_report(
            truth[covered],
            predictions[covered],
            target_names=list(ALLOWED_LABELS),
            zero_division=0,
            output_dict=True,
        ),
    }


STRATEGIES = ("mean", "max-confidence", "top2-mean", "confidence-weighted")


def aggregate(calibrated: np.ndarray, strategy: str) -> np.ndarray:
    """Reduce per-window distributions to one.

    `mean` is the plain average. `max-confidence` keeps the single window the
    model was surest about, which is the closest thing to "pick the best
    segment". `top2-mean` averages the two surest windows, and
    `confidence-weighted` weights every window by its own peak probability so
    an undecided window contributes proportionally less.
    """
    if len(calibrated) == 1:
        return calibrated[0]
    confidence = calibrated.max(axis=1)
    if strategy == "mean":
        return calibrated.mean(axis=0)
    if strategy == "max-confidence":
        return calibrated[int(np.argmax(confidence))]
    if strategy == "top2-mean":
        order = np.argsort(confidence)[::-1][:2]
        return calibrated[order].mean(axis=0)
    if strategy == "confidence-weighted":
        weights = confidence / confidence.sum()
        return (calibrated * weights[:, np.newaxis]).sum(axis=0)
    raise ValueError(f"unknown strategy: {strategy}")


def run(config_path: Path, max_windows: int, use_gate: bool, strategy: str) -> int:
    config = yaml.safe_load(config_path.read_text(encoding="utf-8"))
    checkpoint_dir = ML_ROOT / config["paths"]["checkpoint_dir"]
    export_dir = ML_ROOT / config["paths"]["export_dir"]
    model_name = config["model"]["name"]

    evaluation = json.loads(
        (checkpoint_dir / "evaluation_report.json").read_text(encoding="utf-8")
    )
    threshold = float(evaluation["abstentionThreshold"])
    temperature = float(evaluation["temperature"])

    classifier = TfliteScorer(export_dir / f"{model_name}.tflite")

    gate = None
    gate_threshold = 0.0
    gate_cry_index = 0
    if use_gate:
        gate_metadata_path = export_dir / "cry_gate_v1_metadata.json"
        if gate_metadata_path.exists():
            gate_metadata = json.loads(gate_metadata_path.read_text(encoding="utf-8"))
            gate_threshold = float(gate_metadata["cryThreshold"])
            gate_cry_index = list(gate_metadata["labels"]).index("cry")
            gate = TfliteScorer(export_dir / "cry_gate_v1.tflite")
        else:
            print("cry_gate_v1 not exported; running without the gate.")

    rows = rows_for_split(
        load_manifest(ML_ROOT / config["paths"]["manifest"]), "test"
    )
    truth = np.array([LABEL_TO_INDEX[row.label] for row in rows])

    single_probabilities = np.zeros((len(rows), len(ALLOWED_LABELS)))
    voted_probabilities = np.zeros((len(rows), len(ALLOWED_LABELS)))
    split_votes = 0
    windows_used: list[int] = []

    for index, row in enumerate(rows):
        log_mel = normalised_log_mel(ML_ROOT / row.file_path)
        tensors = windows_for(log_mel, max_windows)

        calibrated = np.stack(
            [
                apply_temperature(classifier(tensor)[np.newaxis], temperature)[0]
                for tensor in tensors
            ]
        )
        single_probabilities[index] = calibrated[0]

        keep = [0]
        if gate is not None:
            for window_index in range(1, len(tensors)):
                cry_probability = gate(tensors[window_index])[gate_cry_index]
                if cry_probability >= gate_threshold:
                    keep.append(window_index)
        else:
            keep = list(range(len(tensors)))

        voting = calibrated[keep]
        aggregated = aggregate(voting, strategy)
        voted_probabilities[index] = aggregated
        windows_used.append(len(keep))

        winners = np.argmax(voting, axis=1)
        best = int(np.argmax(aggregated))
        if int(np.sum(winners == best)) * 2 < len(voting):
            split_votes += 1

    single = metrics_for(
        truth,
        np.argmax(single_probabilities, axis=1),
        np.max(single_probabilities, axis=1),
        threshold,
    )
    voted = metrics_for(
        truth,
        np.argmax(voted_probabilities, axis=1),
        np.max(voted_probabilities, axis=1),
        threshold,
    )

    print(f"Model            : {model_name}")
    print(f"Test clips       : {len(rows)}")
    print(f"Windows per clip : max {max_windows}, mean used {np.mean(windows_used):.2f}")
    print(f"Gate filtering   : {'on' if gate is not None else 'off'}")
    print(f"Strategy         : {strategy}")
    print(f"Split votes      : {split_votes} of {len(rows)}")
    print()
    header = f"{'':18}{'coverage':>10}{'accuracy':>10}{'macroF1':>10}"
    print(header)
    for name, block in (("single window", single), (strategy, voted)):
        print(
            f"{name:18}{block['coverage']:>9.1%}"
            f"{block['accuracyCovered']:>10.1%}{block['macroF1Covered']:>10.3f}"
        )
    print()
    print(
        "macro F1 delta   : "
        f"{voted['macroF1Covered'] - single['macroF1Covered']:+.3f}"
    )

    report = {
        "model": model_name,
        "testClips": len(rows),
        "maxWindows": max_windows,
        "meanWindowsUsed": float(np.mean(windows_used)),
        "gateFiltering": gate is not None,
        "strategy": strategy,
        "splitVotes": split_votes,
        "abstentionThreshold": threshold,
        "temperature": temperature,
        "singleWindow": single,
        "windowVoting": voted,
    }
    output = ML_ROOT / "data" / "reports" / f"window_voting_{strategy}.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(f"Report: {output}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Compare single-window inference with multi-window voting."
    )
    parser.add_argument(
        "--config", type=Path, default=ML_ROOT / "configs" / "baseline_v9.yaml"
    )
    parser.add_argument("--max-windows", type=int, default=DEFAULT_WINDOW_COUNT)
    parser.add_argument("--no-gate", action="store_true")
    parser.add_argument("--strategy", choices=STRATEGIES, default="mean")
    args = parser.parse_args()
    return run(args.config, args.max_windows, not args.no_gate, args.strategy)


if __name__ == "__main__":
    raise SystemExit(main())
