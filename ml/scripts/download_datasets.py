"""Download public baby-cry datasets for POC training."""

from __future__ import annotations

import argparse
import csv
import json
import os
import shutil
import subprocess
import sys
import zipfile
from dataclasses import asdict, dataclass
from datetime import UTC, datetime
from pathlib import Path
from urllib.request import urlretrieve

ML_ROOT = Path(__file__).resolve().parents[1]
RAW_DIR = ML_ROOT / "data" / "raw"
INVENTORY_PATH = RAW_DIR / "dataset_inventory.json"

DONATEACRY_ZIP_URL = (
    "https://github.com/gveres/donateacry-corpus/archive/refs/heads/master.zip"
)
DONATEACRY_CLEANED_SUBPATH = (
    "donateacry-corpus-master/donateacry_corpus_cleaned_and_updated_data"
)
ESC50_ZIP_URL = "https://github.com/karolpiczak/ESC-50/archive/refs/heads/master.zip"
HF_BABY_CRYING_SOUND = "mahmudulhasan01/baby_crying_sound"

KAGGLE_DATASETS = (
    ("warcoder/infant-cry-audio-corpus", "infant-cry-audio-corpus", "ODbL-1.0"),
    ("sanmithasadhish/infant-cry-dataset", "infant-cry-dataset", "MIT"),
)

# Cry-class folders we keep from the expanded HF bundle.
HF_CRY_FOLDERS = (
    "belly pain",
    "burping",
    "cold_hot",
    "discomfort",
    "hungry",
    "tired",
)


@dataclass(frozen=True)
class DatasetRecord:
    id: str
    status: str
    license: str
    source_url: str
    local_path: str
    clip_count: int
    notes: str


def _progress_hook(block_number: int, block_size: int, total_size: int) -> None:
    if total_size <= 0:
        return
    downloaded = block_number * block_size
    percent = min(100, downloaded * 100 // total_size)
    print(f"\rDownloading... {percent}%", end="", flush=True)


def _count_audio(root: Path) -> int:
    patterns = ("*.wav", "*.ogg", "*.m4a", "*.caf", "*.mp3")
    return sum(len(list(root.rglob(pattern))) for pattern in patterns)


def download_donateacry(destination: Path) -> DatasetRecord:
    destination.mkdir(parents=True, exist_ok=True)
    target = destination / "donateacry"
    if target.exists() and any(target.rglob("*.wav")):
        clip_count = _count_audio(target)
        print(f"Donate-a-Cry already present at {target} ({clip_count} clips)")
        return DatasetRecord(
            id="donateacry",
            status="cached",
            license="ODbL-1.0",
            source_url="https://github.com/gveres/donateacry-corpus",
            local_path=str(target.relative_to(ML_ROOT)).replace("\\", "/"),
            clip_count=clip_count,
            notes="Cleaned KTH corpus; primary POC source.",
        )

    zip_path = destination / "donateacry-corpus-master.zip"
    print("Fetching Donate-a-Cry from GitHub...")
    urlretrieve(DONATEACRY_ZIP_URL, zip_path, reporthook=_progress_hook)
    print()

    extract_root = destination / "_extract_donateacry"
    if extract_root.exists():
        shutil.rmtree(extract_root)
    extract_root.mkdir(parents=True)

    with zipfile.ZipFile(zip_path, "r") as archive:
        members = [
            name
            for name in archive.namelist()
            if name.startswith(DONATEACRY_CLEANED_SUBPATH)
            and not name.endswith("/")
        ]
        if not members:
            raise RuntimeError(
                "Expected cleaned Donate-a-Cry folder not found in archive. "
                "Repository layout may have changed."
            )
        for member in members:
            archive.extract(member, extract_root)

    cleaned_src = extract_root / DONATEACRY_CLEANED_SUBPATH
    if target.exists():
        shutil.rmtree(target)
    shutil.move(str(cleaned_src), str(target))

    license_text = (
        "Donate-a-Cry corpus\n"
        "License: Open Database License (ODbL) v1.0\n"
        "Source: https://github.com/gveres/donateacry-corpus\n"
        "Contents license: Database Contents License (DbCL) v1.0\n"
        "Verify commercial use with legal review before public release.\n"
    )
    (target / "LICENSE.txt").write_text(license_text, encoding="utf-8")

    shutil.rmtree(extract_root, ignore_errors=True)
    zip_path.unlink(missing_ok=True)

    clip_count = _count_audio(target)
    print(f"Donate-a-Cry ready: {clip_count} audio files in {target}")
    return DatasetRecord(
        id="donateacry",
        status="downloaded",
        license="ODbL-1.0",
        source_url="https://github.com/gveres/donateacry-corpus",
        local_path=str(target.relative_to(ML_ROOT)).replace("\\", "/"),
        clip_count=clip_count,
        notes="Cleaned KTH corpus; primary POC source.",
    )


def download_baby_crying_sound_hf(destination: Path) -> DatasetRecord:
    try:
        from huggingface_hub import snapshot_download
    except ImportError as exc:
        raise RuntimeError(
            "Install huggingface_hub first: pip install huggingface_hub"
        ) from exc

    destination.mkdir(parents=True, exist_ok=True)
    target = destination / "baby_crying_sound"
    cry_root = target / "baby_crying_sound"
    expected_min_clips = 900
    if cry_root.exists() and _count_audio(cry_root) >= expected_min_clips:
        clip_count = _count_audio(cry_root)
        print(f"baby_crying_sound already present at {target} ({clip_count} clips)")
        return DatasetRecord(
            id="baby_crying_sound_hf",
            status="cached",
            license="unknown (HF uploader; verify before commercial release)",
            source_url="https://huggingface.co/datasets/mahmudulhasan01/baby_crying_sound",
            local_path=str(target.relative_to(ML_ROOT)).replace("\\", "/"),
            clip_count=clip_count,
            notes="Expanded Donate-a-Cry bundle with augmented minority-class clips.",
        )

    print(f"Fetching {HF_BABY_CRYING_SOUND} from Hugging Face...")
    snapshot_download(
        repo_id=HF_BABY_CRYING_SOUND,
        repo_type="dataset",
        local_dir=target,
        allow_patterns=[f"baby_crying_sound/{folder}/**" for folder in HF_CRY_FOLDERS]
        + ["README.md", "LICENSE*"],
        max_workers=1,
    )

    clip_count = _count_audio(cry_root)
    license_text = (
        "Baby Crying Sound (Hugging Face mirror)\n"
        "Source: https://huggingface.co/datasets/mahmudulhasan01/baby_crying_sound\n"
        "Derived from Donate-a-Cry with additional augmented clips.\n"
        "License on HF is marked unknown; verify before commercial release.\n"
    )
    (target / "LICENSE.txt").write_text(license_text, encoding="utf-8")

    print(f"baby_crying_sound ready: {clip_count} cry-class audio files in {target}")
    return DatasetRecord(
        id="baby_crying_sound_hf",
        status="downloaded",
        license="unknown (HF uploader; verify before commercial release)",
        source_url="https://huggingface.co/datasets/mahmudulhasan01/baby_crying_sound",
        local_path=str(target.relative_to(ML_ROOT)).replace("\\", "/"),
        clip_count=clip_count,
        notes="Expanded Donate-a-Cry bundle with augmented minority-class clips.",
    )


def download_esc50_crying_baby(destination: Path) -> DatasetRecord:
    destination.mkdir(parents=True, exist_ok=True)
    target = destination / "esc50_crying_baby"
    if target.exists() and any(target.glob("*.wav")):
        clip_count = len(list(target.glob("*.wav")))
        print(f"ESC-50 crying_baby already present at {target} ({clip_count} clips)")
        return DatasetRecord(
            id="esc50_crying_baby",
            status="cached",
            license="CC-BY-NC-3.0",
            source_url="https://github.com/karolpiczak/ESC-50",
            local_path=str(target.relative_to(ML_ROOT)).replace("\\", "/"),
            clip_count=clip_count,
            notes="Non-commercial only; useful for cry detection negatives, not need labels.",
        )

    zip_path = destination / "ESC-50-master.zip"
    print("Fetching ESC-50 crying_baby subset from GitHub...")
    urlretrieve(ESC50_ZIP_URL, zip_path, reporthook=_progress_hook)
    print()

    extract_root = destination / "_extract_esc50"
    if extract_root.exists():
        shutil.rmtree(extract_root)
    extract_root.mkdir(parents=True)

    with zipfile.ZipFile(zip_path, "r") as archive:
        archive.extractall(extract_root)

    repo_root = extract_root / "ESC-50-master"
    meta_path = repo_root / "meta" / "esc50.csv"
    audio_dir = repo_root / "audio"
    target.mkdir(parents=True, exist_ok=True)

    copied = 0
    with meta_path.open(encoding="utf-8", newline="") as handle:
        for row in csv.DictReader(handle):
            if row["category"] != "crying_baby":
                continue
            src = audio_dir / row["filename"]
            if src.exists():
                shutil.copy2(src, target / row["filename"])
                copied += 1

    license_text = (
        "ESC-50 crying_baby subset\n"
        "License: Creative Commons Attribution Non Commercial 3.0 (CC-BY-NC-3.0)\n"
        "Source: https://github.com/karolpiczak/ESC-50\n"
        "Not suitable for commercial BabySense training without separate license review.\n"
    )
    (target / "LICENSE.txt").write_text(license_text, encoding="utf-8")

    shutil.rmtree(extract_root, ignore_errors=True)
    zip_path.unlink(missing_ok=True)

    print(f"ESC-50 crying_baby ready: {copied} WAV files in {target}")
    return DatasetRecord(
        id="esc50_crying_baby",
        status="downloaded",
        license="CC-BY-NC-3.0",
        source_url="https://github.com/karolpiczak/ESC-50",
        local_path=str(target.relative_to(ML_ROOT)).replace("\\", "/"),
        clip_count=copied,
        notes="Non-commercial only; useful for cry detection negatives, not need labels.",
    )


def download_kaggle_datasets(destination: Path) -> list[DatasetRecord]:
    if not os.environ.get("KAGGLE_API_TOKEN") and not (
        Path.home() / ".kaggle" / "access_token"
    ).exists():
        print(
            "Skipping Kaggle datasets: set KAGGLE_API_TOKEN or ~/.kaggle/access_token",
            file=sys.stderr,
        )
        return []

    kaggle_root = destination / "kaggle"
    kaggle_root.mkdir(parents=True, exist_ok=True)
    kaggle_bin = ML_ROOT / ".venv" / "Scripts" / "kaggle.exe"
    if not kaggle_bin.exists():
        kaggle_bin = Path("kaggle")

    records: list[DatasetRecord] = []
    for slug, folder_name, license_id in KAGGLE_DATASETS:
        target = kaggle_root / folder_name
        if target.exists() and _count_audio(target) > 0:
            clip_count = _count_audio(target)
            print(f"Kaggle {slug} already present at {target} ({clip_count} clips)")
            records.append(
                DatasetRecord(
                    id=f"kaggle_{folder_name}",
                    status="cached",
                    license=license_id,
                    source_url=f"https://www.kaggle.com/datasets/{slug}",
                    local_path=str(target.relative_to(ML_ROOT)).replace("\\", "/"),
                    clip_count=clip_count,
                    notes="Downloaded via Kaggle API.",
                )
            )
            continue

        target.mkdir(parents=True, exist_ok=True)
        print(f"Fetching Kaggle dataset {slug}...")
        subprocess.run(
            [
                str(kaggle_bin),
                "datasets",
                "download",
                "-d",
                slug,
                "-p",
                str(target),
                "--unzip",
            ],
            check=True,
        )
        clip_count = _count_audio(target)
        records.append(
            DatasetRecord(
                id=f"kaggle_{folder_name}",
                status="downloaded",
                license=license_id,
                source_url=f"https://www.kaggle.com/datasets/{slug}",
                local_path=str(target.relative_to(ML_ROOT)).replace("\\", "/"),
                clip_count=clip_count,
                notes="Downloaded via Kaggle API.",
            )
        )
        print(f"Kaggle {slug} ready: {clip_count} audio files in {target}")

    return records


def write_inventory(records: list[DatasetRecord], skipped: list[dict[str, str]]) -> None:
    INVENTORY_PATH.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "updatedAt": datetime.now(UTC).isoformat(),
        "datasets": [asdict(record) for record in records],
        "skippedRequiresCredentials": skipped,
    }
    INVENTORY_PATH.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    print(f"Inventory written to {INVENTORY_PATH}")


SKIPPED_DATASETS = [
    {
        "id": "icsd",
        "reason": "Hugging Face gated dataset; requires token + access approval.",
        "url": "https://huggingface.co/datasets/QingyuLiu1/ICSD",
    },
    {
        "id": "cryceleb2023",
        "reason": "Gated research dataset; speaker-ID focused, not need labels.",
        "url": "https://huggingface.co/datasets/Ubenwa/CryCeleb2023",
    },
    {
        "id": "baby_chillanto",
        "reason": "Academic license; request via email (kargaxxi@inaoep.mx).",
        "url": "https://doi.org/10.48550/arxiv.2102.02909",
    },
    {
        "id": "axondata_commercial",
        "reason": "Commercial 50h corpus; paid access via Axonlabs.",
        "url": "https://huggingface.co/datasets/AxonData/infant-cry-detection-dataset",
    },
]


def main() -> int:
    parser = argparse.ArgumentParser(description="Download POC training datasets.")
    parser.add_argument(
        "--dataset",
        choices=(
            "donateacry",
            "baby_crying_sound_hf",
            "esc50_crying_baby",
            "kaggle",
            "all",
        ),
        default="all",
        help="Which dataset to download (default: all public auto-download sources).",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=RAW_DIR,
        help="Raw data output directory.",
    )
    args = parser.parse_args()

    records: list[DatasetRecord] = []
    selected = {
        "donateacry",
        "baby_crying_sound_hf",
        "esc50_crying_baby",
        "kaggle",
    }
    if args.dataset != "all":
        selected = {args.dataset}

    if "donateacry" in selected:
        records.append(download_donateacry(args.output))
    if "baby_crying_sound_hf" in selected:
        records.append(download_baby_crying_sound_hf(args.output))
    if "esc50_crying_baby" in selected:
        records.append(download_esc50_crying_baby(args.output))
    if "kaggle" in selected:
        records.extend(download_kaggle_datasets(args.output))

    write_inventory(records, SKIPPED_DATASETS)
    print("Download complete.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
