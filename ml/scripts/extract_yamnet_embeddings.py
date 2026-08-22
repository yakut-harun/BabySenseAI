"""Cache YAMNet embeddings for every manifest clip.

The current classifier fine-tunes MobileNetV3 with ImageNet weights on log-Mel
images. Spectrograms are not photographs: ImageNet features encode edges,
textures and object parts, none of which correspond to harmonic structure or
formants. YAMNet is trained on AudioSet -- two million clips of real audio,
including infant cries -- so its representation is at least in the right domain.

Embeddings are cached once so cross-validation costs seconds per fold instead of
an hour, which is what makes a repeated, honest evaluation affordable at all.
"""

from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

import numpy as np

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from training.features import load_pcm16k_mono  # noqa: E402

YAMNET_HANDLE = "https://tfhub.dev/google/yamnet/1"


def pool(frames: np.ndarray) -> np.ndarray:
    """Mean and standard deviation across time.

    A cry is not a stationary sound: the mean alone discards the rise-and-fall
    that separates a rhythmic hunger cry from a continuous pain cry, so the
    per-dimension spread is carried alongside it.
    """
    if frames.ndim != 2 or frames.shape[0] == 0:
        raise ValueError(f"unexpected embedding shape {frames.shape}")
    return np.concatenate([frames.mean(axis=0), frames.std(axis=0)]).astype(np.float32)


def main() -> int:
    parser = argparse.ArgumentParser(description="Cache YAMNet embeddings.")
    parser.add_argument(
        "--manifest", type=Path, default=ML_ROOT / "data/manifests/v1_manifest.csv"
    )
    parser.add_argument(
        "--output", type=Path, default=ML_ROOT / "data/processed/yamnet_embeddings.npz"
    )
    args = parser.parse_args()

    import tensorflow_hub as hub

    model = hub.load(YAMNET_HANDLE)

    with args.manifest.open(encoding="utf-8", newline="") as handle:
        rows = list(csv.DictReader(handle))

    sample_ids: list[str] = []
    vectors: list[np.ndarray] = []
    for index, row in enumerate(rows, start=1):
        samples = load_pcm16k_mono(ML_ROOT / row["file_path"])
        _, embeddings, _ = model(samples)
        sample_ids.append(row["sample_id"])
        vectors.append(pool(embeddings.numpy()))
        if index % 100 == 0:
            print(f"  {index}/{len(rows)}")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(
        args.output,
        sample_ids=np.array(sample_ids),
        embeddings=np.stack(vectors, axis=0),
    )
    print(f"Wrote {len(vectors)} embeddings of dim {vectors[0].size} to {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
