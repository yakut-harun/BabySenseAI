"""Resample, segment and quality-filter raw audio for training."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from dataclasses import asdict, dataclass
from pathlib import Path

import librosa
import numpy as np
import soundfile as sf

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from shared.constants import (  # noqa: E402
    DONATEACRY_CONSENT,
    DONATEACRY_LABEL_MAP,
    DONATEACRY_LICENSE,
    DONATEACRY_SOURCE,
    HF_BABY_CRYING_SOUND_CONSENT,
    HF_BABY_CRYING_SOUND_LABEL_MAP,
    HF_BABY_CRYING_SOUND_LICENSE,
    HF_BABY_CRYING_SOUND_SOURCE,
    MAX_DURATION_MS,
    MIN_DURATION_MS,
    SAMPLE_RATE_HZ,
    TARGET_DURATION_MS,
)

UUID_PATTERN = re.compile(
    r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
)
AUDIO_EXTENSIONS = {".wav", ".ogg", ".mp3", ".flac"}


@dataclass(frozen=True)
class ProcessedClip:
    sample_id: str
    source_file: str
    source_label: str
    label: str
    baby_id: str
    output_path: str
    duration_ms: int
    speech_or_cry_activity_ratio: float
    clipping_ratio: float
    snr_db: float
    noise_level: str
    license: str
    consent: str
    source: str
    source_checksum_sha256: str


#: Prefix marking a clip whose infant identity is unknown rather than distinct.
UNKNOWN_BABY_PREFIX = "unknown:"


def extract_baby_id(filename: str) -> str:
    """Recover the contributing infant's identity, or admit it is unknown.

    Only donate-a-cry filenames carry a real identifier. The rest used to get a
    synthetic id derived from the filename, which quietly asserted that every
    clip came from a different baby. Nothing supports that: the numbered clips
    are sequential, so consecutive files are plausibly one infant in one
    session. Since baby ids are what make the splits disjoint, a fabricated id
    does not merely lose information -- it manufactures a guarantee.

    Returning a marked id keeps the rows distinguishable while letting the
    manifest builder recognise that the grouping cannot be trusted.
    """
    match = UUID_PATTERN.search(filename)
    if match:
        return match.group(0).upper()
    return f"{UNKNOWN_BABY_PREFIX}{Path(filename).stem[:32]}"


def has_known_baby_identity(baby_id: str) -> bool:
    return not baby_id.startswith(UNKNOWN_BABY_PREFIX)


def is_donateacry_origin(filename: str) -> bool:
    return UUID_PATTERN.search(filename) is not None


def clip_provenance(filename: str) -> tuple[str, str, str]:
    if is_donateacry_origin(filename):
        return DONATEACRY_LICENSE, DONATEACRY_CONSENT, DONATEACRY_SOURCE
    return (
        HF_BABY_CRYING_SOUND_LICENSE,
        HF_BABY_CRYING_SOUND_CONSENT,
        HF_BABY_CRYING_SOUND_SOURCE,
    )


def measure_clipping_ratio(samples: np.ndarray) -> float:
    peak = np.max(np.abs(samples))
    if peak <= 0:
        return 0.0
    return float(np.mean(np.abs(samples) >= 0.99 * peak))


# Matches AudioQualityGate.minActivityRatio in the Flutter app. A corpus that
# excludes clips the phone would happily analyse trains the model on a
# distribution it never meets in production.
MIN_ACTIVITY_RATIO = 0.08
MAX_CLIPPING_RATIO = 0.05


def adaptive_activity_floor(rms: np.ndarray) -> float:
    """Energy floor derived from the clip itself, mirroring the on-device gate.

    This must stay in step with ``adaptiveActivityFloor`` in
    lib/services/audio_signal_metrics.dart. The app and the training curation
    should agree on what counts as activity; if they drift, clips the phone
    happily analyses are ones the corpus threw away.
    """
    if rms.size == 0:
        return float("inf")
    noise_floor = float(np.percentile(rms, 20))
    peak = float(np.max(rms))
    # Lift the floor above a noisy room, but never past half the peak, so the
    # loudest frames always survive.
    noise_aware = min(noise_floor * 2.5, peak * 0.5)
    return max(peak * 0.15, noise_aware, 1e-4)


def measure_activity_ratio(samples: np.ndarray, frame_length: int = 400, hop: int = 160) -> float:
    """Fraction of frames that stand out from this clip's own noise floor.

    The previous rule was ``mean(rms >= 1.5 * median(rms))``, which inverts the
    quality it was meant to measure: on a steady signal the median sits near the
    peak, almost no frame reaches 1.5x it, and the score collapses toward zero.
    A baby crying without pause therefore scored *lower* than one crying into a
    mostly silent room, and the ``activity < 0.20`` filter discarded 85 of 457
    donate-a-cry clips - the cleanest, most sustained cries first.
    """
    if samples.size == 0:
        return 0.0
    rms = librosa.feature.rms(y=samples, frame_length=frame_length, hop_length=hop)[0]
    if rms.size == 0:
        return 0.0
    return float(np.mean(rms >= adaptive_activity_floor(rms)))


def estimate_snr_db(samples: np.ndarray) -> float:
    if samples.size < SAMPLE_RATE_HZ:
        return 0.0
    frame = 400
    hop = 160
    rms = librosa.feature.rms(y=samples, frame_length=frame, hop_length=hop)[0]
    if rms.size == 0:
        return 0.0
    noise_floor = float(np.percentile(rms, 10))
    signal_level = float(np.percentile(rms, 90))
    if noise_floor <= 1e-8:
        return 30.0
    ratio = signal_level / noise_floor
    return float(20.0 * np.log10(max(ratio, 1.0)))


def noise_level_from_snr(snr_db: float) -> str:
    if snr_db >= 18:
        return "quiet"
    if snr_db >= 10:
        return "moderate"
    return "noisy"


def ensure_minimum_duration(samples: np.ndarray) -> np.ndarray | None:
    min_samples = int(SAMPLE_RATE_HZ * MIN_DURATION_MS / 1000)
    if samples.size >= min_samples:
        return samples
    if samples.size < int(SAMPLE_RATE_HZ * 5):
        return None
    pad = min_samples - samples.size
    return np.pad(samples, (0, pad), mode="constant")


def select_window(samples: np.ndarray, target_ms: int = TARGET_DURATION_MS) -> np.ndarray:
    target_samples = int(SAMPLE_RATE_HZ * target_ms / 1000)
    if samples.size <= target_samples:
        return samples
    frame = 400
    hop = 160
    rms = librosa.feature.rms(y=samples, frame_length=frame, hop_length=hop)[0]
    if rms.size == 0:
        return samples[:target_samples]
    window_frames = max(1, target_samples // hop)
    if rms.size <= window_frames:
        return samples[:target_samples]
    kernel = np.ones(window_frames)
    scores = np.convolve(rms, kernel, mode="valid")
    best_start_frame = int(np.argmax(scores))
    start = best_start_frame * hop
    end = start + target_samples
    return samples[start:end]


def load_and_resample(path: Path) -> np.ndarray:
    samples, sample_rate = librosa.load(path, sr=None, mono=True)
    if sample_rate != SAMPLE_RATE_HZ:
        samples = librosa.resample(samples, orig_sr=sample_rate, target_sr=SAMPLE_RATE_HZ)
    return samples.astype(np.float32)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def process_clip(
    path: Path,
    source_label: str,
    label: str,
    output_dir: Path,
    license_id: str,
    consent: str,
    source: str,
) -> ProcessedClip | None:
    samples = load_and_resample(path)
    samples = ensure_minimum_duration(samples)
    if samples is None:
        return None

    duration_ms = int(samples.size * 1000 / SAMPLE_RATE_HZ)

    if duration_ms > MAX_DURATION_MS:
        samples = select_window(samples, TARGET_DURATION_MS)
        duration_ms = int(samples.size * 1000 / SAMPLE_RATE_HZ)

    activity = measure_activity_ratio(samples)
    clipping = measure_clipping_ratio(samples)
    if activity < MIN_ACTIVITY_RATIO or clipping > MAX_CLIPPING_RATIO:
        return None

    snr_db = estimate_snr_db(samples)
    baby_id = extract_baby_id(path.name)
    sample_id = f"{source_label}-{path.stem}"[:120]

    output_dir.mkdir(parents=True, exist_ok=True)
    output_path = output_dir / f"{sample_id}.wav"
    sf.write(output_path, samples, SAMPLE_RATE_HZ, subtype="PCM_16")

    return ProcessedClip(
        sample_id=sample_id,
        source_file=str(path),
        source_label=source_label,
        label=label,
        baby_id=baby_id,
        output_path=str(output_path.relative_to(ML_ROOT)).replace("\\", "/"),
        duration_ms=duration_ms,
        speech_or_cry_activity_ratio=round(activity, 4),
        clipping_ratio=round(clipping, 4),
        snr_db=round(snr_db, 2),
        noise_level=noise_level_from_snr(snr_db),
        license=license_id,
        consent=consent,
        source=source,
        source_checksum_sha256=sha256_file(path),
    )


def preprocess_donateacry(raw_dir: Path, processed_dir: Path) -> list[ProcessedClip]:
    source_root = raw_dir / "donateacry"
    if not source_root.exists():
        print(f"Warning: Donate-a-Cry not found at {source_root}, skipping.")
        return []

    clips: list[ProcessedClip] = []
    skipped = 0
    for folder_code, label in DONATEACRY_LABEL_MAP.items():
        folder = source_root / folder_code
        if not folder.is_dir():
            continue
        for wav_path in sorted(folder.glob("*.wav")):
            result = process_clip(
                wav_path,
                source_label=folder_code,
                label=label,
                output_dir=processed_dir / "donateacry" / label,
                license_id=DONATEACRY_LICENSE,
                consent=DONATEACRY_CONSENT,
                source=DONATEACRY_SOURCE,
            )
            if result is None:
                skipped += 1
            else:
                clips.append(result)

    print(f"Donate-a-Cry: processed {len(clips)} clips, skipped {skipped}.")
    return clips


def preprocess_baby_crying_sound_hf(raw_dir: Path, processed_dir: Path) -> list[ProcessedClip]:
    """Process HF dataset; dedupe by filename (includes all Donate-a-Cry clips)."""
    source_root = raw_dir / "baby_crying_sound" / "baby_crying_sound"
    if not source_root.exists():
        alt = raw_dir / "baby_crying_sound"
        source_root = alt if alt.is_dir() else source_root
    if not source_root.exists():
        print(f"Warning: HF baby_crying_sound not found at {source_root}, skipping.")
        return []

    seen_names: set[str] = set()
    clips: list[ProcessedClip] = []
    skipped = 0
    duplicates = 0

    for folder_name, label in HF_BABY_CRYING_SOUND_LABEL_MAP.items():
        folder = source_root / folder_name
        if not folder.is_dir():
            print(f"Warning: missing HF folder {folder}")
            continue
        for audio_path in sorted(folder.iterdir()):
            if audio_path.suffix.lower() not in AUDIO_EXTENSIONS:
                continue
            key = audio_path.name.lower()
            if key in seen_names:
                duplicates += 1
                continue
            seen_names.add(key)

            license_id, consent, source = clip_provenance(audio_path.name)
            source_label = folder_name.replace(" ", "_")
            result = process_clip(
                audio_path,
                source_label=source_label,
                label=label,
                output_dir=processed_dir / "baby_crying_sound_hf" / label,
                license_id=license_id,
                consent=consent,
                source=source,
            )
            if result is None:
                skipped += 1
            else:
                clips.append(result)

    print(
        f"HF baby_crying_sound: processed {len(clips)} clips, "
        f"skipped {skipped}, deduped {duplicates}."
    )
    return clips


def write_metadata(clips: list[ProcessedClip], processed_dir: Path) -> None:
    metadata_path = processed_dir / "preprocess_metadata.json"
    metadata_path.parent.mkdir(parents=True, exist_ok=True)
    metadata_path.write_text(
        json.dumps([asdict(c) for c in clips], indent=2),
        encoding="utf-8",
    )
    print(f"Metadata written: {len(clips)} clips -> {metadata_path}")


def deduplicate_clips(clips: list[ProcessedClip]) -> tuple[list[ProcessedClip], int]:
    """Keep one copy of byte-identical source audio across all admitted sources."""
    kept: list[ProcessedClip] = []
    checksums: set[str] = set()
    duplicates = 0
    for clip in clips:
        if clip.source_checksum_sha256 in checksums:
            (ML_ROOT / clip.output_path).unlink(missing_ok=True)
            duplicates += 1
            continue
        checksums.add(clip.source_checksum_sha256)
        kept.append(clip)
    return kept, duplicates


def main() -> int:
    parser = argparse.ArgumentParser(description="Preprocess raw audio for training.")
    parser.add_argument(
        "--raw-dir",
        type=Path,
        default=ML_ROOT / "data" / "raw",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=ML_ROOT / "data" / "processed",
    )
    parser.add_argument(
        "--source",
        choices=("donateacry", "baby_crying_sound_hf", "all"),
        default="all",
        help="Primary training source is baby_crying_sound_hf (includes Donate-a-Cry).",
    )
    args = parser.parse_args()

    all_clips: list[ProcessedClip] = []

    if args.source in ("baby_crying_sound_hf", "all"):
        all_clips.extend(preprocess_baby_crying_sound_hf(args.raw_dir, args.output_dir))
    elif args.source == "donateacry":
        all_clips.extend(preprocess_donateacry(args.raw_dir, args.output_dir))

    if not all_clips:
        print("No clips processed.", file=sys.stderr)
        return 1

    unique_clips, duplicates = deduplicate_clips(all_clips)
    write_metadata(unique_clips, args.output_dir)
    print(f"Cross-source duplicate clips removed: {duplicates}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
