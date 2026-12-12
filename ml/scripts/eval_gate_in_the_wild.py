"""Measure the cry gate the way a nursery will exercise it, not the way the corpus does.

``gate_report.json`` says the gate rejects non-cry audio at 1.00 and recalls
cries at 0.967. Both figures come from 200 pre-trimmed clips in which the cry is
the loudest thing present and the negatives are 49 clips from a single source.
Neither condition holds in a bedroom, and the published external-validity
evidence for this exact task is brutal: Yao et al. (arXiv:2005.07036) measured
the same model family at F1 0.656 on in-lab clips and 0.236 on continuous home
audio, precision collapsing to 0.143.

This script answers two questions the clip-level report cannot, using only the
corpus already in the repository:

1. How far does cry recall fall when the cry is *not* the loudest thing in the
   room? Each held-out cry is mixed with a held-out non-cry recording at a
   series of signal-to-noise ratios.
2. What would a parent actually experience? Crying is rare in continuous audio
   (~3.6% of the hours in Yao et al.'s unfiltered real-world set), and at that
   prevalence the precision a monitor delivers is governed by specificity, which
   49 negatives pin down only loosely. Both are reported with a Wilson interval
   so the sample size is visible in the number.

This measures robustness to additive noise. It does not measure reverberation,
microphone response, clipping, or the sounds missing from the corpus entirely
(adult speech, older siblings, television). It is a lower bound on the gap, not
an estimate of it.
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import sys
from pathlib import Path

import numpy as np
import soundfile as sf
from tensorflow import keras

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from shared.constants import SAMPLE_RATE_HZ  # noqa: E402
from training.features import load_pcm16k_mono, pcm_to_log_mel  # noqa: E402
from training.train_cry_gate import CRY_INDEX  # noqa: E402

# Yao et al., Table 1: 14.7 crying hours in 408 hours of unfiltered home audio.
REAL_WORLD_CRY_PREVALENCE = 14.7 / 408


def wilson_interval(successes: int, trials: int, z: float = 1.96) -> tuple[float, float]:
    """Interval that stays inside [0, 1] when the count is 0 or n.

    A normal approximation gives 49/49 the degenerate interval [1.0, 1.0],
    which is the mistake this whole script exists to avoid.
    """
    if trials == 0:
        return (0.0, 1.0)
    p = successes / trials
    denominator = 1 + z**2 / trials
    centre = (p + z**2 / (2 * trials)) / denominator
    margin = z * math.sqrt(p * (1 - p) / trials + z**2 / (4 * trials**2)) / denominator
    return (max(0.0, centre - margin), min(1.0, centre + margin))


def mix_at_snr(signal: np.ndarray, noise: np.ndarray, snr_db: float) -> np.ndarray:
    """Add ``noise`` to ``signal`` at the requested ratio of mean powers."""
    if noise.size == 0:
        return signal
    # Tile short noise, crop long noise: the mixture keeps the cry's duration so
    # the feature extractor sees the same window length it would on device.
    repeats = int(np.ceil(signal.size / noise.size))
    noise = np.tile(noise, repeats)[: signal.size]

    signal_power = float(np.mean(signal**2))
    noise_power = float(np.mean(noise**2))
    if signal_power <= 0 or noise_power <= 0:
        return signal
    scale = math.sqrt(signal_power / (noise_power * 10 ** (snr_db / 10)))
    mixed = signal + scale * noise

    # A phone microphone clips rather than wrapping; normalising only when the
    # mixture exceeds full scale keeps quieter mixtures bit-identical.
    peak = float(np.max(np.abs(mixed)))
    if peak > 1.0:
        mixed = mixed / peak
    return mixed.astype(np.float32)


def write_fixtures(directory: Path, waveforms: list[np.ndarray], names: list[str]) -> None:
    """Render mixtures for `dart run tool/gate_corpus_check.dart`.

    The acoustic gate is pure Dart and tracks pitch, which noise attacks
    differently from the learned gate's spectrogram. Measuring the pair means
    handing Dart the same mixtures, as 16 kHz int16 PCM.
    """
    directory.mkdir(parents=True, exist_ok=True)
    for waveform, name in zip(waveforms, names):
        pcm = np.clip(waveform * 32767.0, -32768, 32767).astype(np.int16)
        sf.write(directory / f"{name}.wav", pcm, SAMPLE_RATE_HZ, subtype="PCM_16")


def cry_probabilities(model: keras.Model, waveforms: list[np.ndarray]) -> np.ndarray:
    features = np.stack(
        [np.stack([pcm_to_log_mel(w)] * 3, axis=-1) for w in waveforms]
    )
    return model.predict(features, verbose=0)[:, CRY_INDEX]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--manifest",
        type=Path,
        default=ML_ROOT / "data/manifests/cry_gate_manifest.csv",
    )
    parser.add_argument(
        "--checkpoint",
        type=Path,
        default=ML_ROOT / "models/checkpoints_cry_gate/best.keras",
    )
    parser.add_argument("--threshold", type=float, default=0.57)
    parser.add_argument(
        "--snr-db",
        type=float,
        nargs="+",
        default=[20.0, 10.0, 5.0, 0.0, -5.0],
        help="20 dB is a quiet room; 0 dB is a cry as loud as the noise.",
    )
    parser.add_argument("--seed", type=int, default=20260812)
    parser.add_argument(
        "--write-fixtures",
        type=Path,
        default=None,
        help=(
            "Also write each mixture as 16 kHz int16 WAV under "
            "<dir>/<level>/{cry,not_cry}/, for the Dart acoustic gate. "
            "Keep it outside the repository: these are measurement inputs."
        ),
    )
    parser.add_argument(
        "--report",
        type=Path,
        default=ML_ROOT / "data/reports/gate_in_the_wild.json",
    )
    args = parser.parse_args()

    with args.manifest.open(encoding="utf-8", newline="") as handle:
        rows = [r for r in csv.DictReader(handle) if r["split"] == "test"]

    cry_rows = [r for r in rows if r["label"] == "cry"]
    not_cry_rows = [r for r in rows if r["label"] == "not_cry"]
    if not cry_rows or not not_cry_rows:
        raise SystemExit(
            f"{args.manifest} has {len(cry_rows)} cry and {len(not_cry_rows)} "
            "non-cry clips in the test split; both classes are required."
        )

    print(f"Held-out clips: {len(cry_rows)} cry, {len(not_cry_rows)} non-cry")
    print("Loading audio...")
    cries = [load_pcm16k_mono(ML_ROOT / r["file_path"]) for r in cry_rows]
    noises = [load_pcm16k_mono(ML_ROOT / r["file_path"]) for r in not_cry_rows]

    model = keras.models.load_model(args.checkpoint)
    rng = np.random.default_rng(args.seed)
    # One fixed noise assignment across every SNR, so the rows of the table
    # differ by level alone and not by which recording was drawn.
    noise_for_cry = [noises[i] for i in rng.integers(0, len(noises), len(cries))]
    noise_for_noise = [
        noises[i] for i in rng.integers(0, len(noises), len(noises))
    ]

    clean_cry = cry_probabilities(model, cries)
    clean_noise = cry_probabilities(model, noises)
    sensitivity = float(np.mean(clean_cry >= args.threshold))
    true_negatives = int(np.sum(clean_noise < args.threshold))
    specificity = true_negatives / len(noises)
    spec_low, spec_high = wilson_interval(true_negatives, len(noises))

    print(f"\nClean clips, threshold {args.threshold:.2f}")
    print(f"  cry recall        {sensitivity:.3f}  ({len(cries)} clips)")
    print(
        f"  non-cry rejection {specificity:.3f}  "
        f"95% CI [{spec_low:.3f}, {spec_high:.3f}]  ({len(noises)} clips)"
    )

    cry_names = [Path(r["file_path"]).stem for r in cry_rows]
    noise_names = [Path(r["file_path"]).stem for r in not_cry_rows]
    if args.write_fixtures:
        write_fixtures(args.write_fixtures / "clean/cry", cries, cry_names)
        write_fixtures(args.write_fixtures / "clean/not_cry", noises, noise_names)

    print("\nCry buried in a held-out non-cry recording:")
    print("   SNR    recall   mean p(cry)")
    snr_results = []
    for snr in args.snr_db:
        mixtures = [
            mix_at_snr(cry, noise, snr)
            for cry, noise in zip(cries, noise_for_cry)
        ]
        if args.write_fixtures:
            write_fixtures(
                args.write_fixtures / f"snr{snr:+.0f}/cry", mixtures, cry_names
            )
        probabilities = cry_probabilities(model, mixtures)
        recall = float(np.mean(probabilities >= args.threshold))
        print(f"  {snr:5.0f} dB  {recall:6.3f}   {float(np.mean(probabilities)):.3f}")
        snr_results.append(
            {
                "snrDb": snr,
                "cryRecall": recall,
                "meanCryProbability": float(np.mean(probabilities)),
            }
        )

    # Two layered non-cry recordings are still non-cry. If the gate starts
    # accepting them, it is keying on loudness and density, not on a cry.
    print("\nTwo layered non-cry recordings (should stay rejected):")
    print("   SNR    false accepts")
    layered_results = []
    for snr in args.snr_db:
        mixtures = [
            mix_at_snr(base, other, snr)
            for base, other in zip(noises, noise_for_noise)
        ]
        if args.write_fixtures:
            write_fixtures(
                args.write_fixtures / f"snr{snr:+.0f}/not_cry", mixtures, noise_names
            )
        probabilities = cry_probabilities(model, mixtures)
        false_accepts = int(np.sum(probabilities >= args.threshold))
        print(f"  {snr:5.0f} dB  {false_accepts:3d} / {len(noises)}")
        layered_results.append(
            {
                "snrDb": snr,
                "falseAccepts": false_accepts,
                "clips": len(noises),
            }
        )

    # What the clip-level figures imply for a monitor listening all night.
    prevalence = REAL_WORLD_CRY_PREVALENCE
    print(
        f"\nPrecision a continuous monitor would deliver at {prevalence:.1%} "
        "cry prevalence"
    )
    print("(Yao et al. arXiv:2005.07036, Table 1: 14.7 cry hours in 408)")
    precision_at_prevalence = {}
    for name, spec in (
        ("measured", specificity),
        ("ci_lower", spec_low),
    ):
        true_pos = prevalence * sensitivity
        false_pos = (1 - prevalence) * (1 - spec)
        precision = true_pos / (true_pos + false_pos) if true_pos + false_pos else 0.0
        precision_at_prevalence[name] = precision
        print(f"  specificity {spec:.3f} ({name:8s}) -> precision {precision:.3f}")

    report = {
        "checkpoint": str(args.checkpoint.relative_to(ML_ROOT)),
        "threshold": args.threshold,
        "seed": args.seed,
        "cryClips": len(cries),
        "notCryClips": len(noises),
        "clean": {
            "cryRecall": sensitivity,
            "notCryRejectionRate": specificity,
            "notCryRejectionCi95": [spec_low, spec_high],
        },
        "cryInNoise": snr_results,
        "layeredNonCry": layered_results,
        "continuousMonitorPrecision": {
            "cryPrevalence": prevalence,
            "prevalenceSource": "Yao et al. arXiv:2005.07036 Table 1 (RW-24h)",
            **precision_at_prevalence,
        },
        "measures": "additive noise only; no reverberation, microphone response or speech",
    }
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"\nWrote {args.report.relative_to(ML_ROOT)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
