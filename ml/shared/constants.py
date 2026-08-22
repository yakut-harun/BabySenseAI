"""Shared ML constants aligned with docs/AI_ARCHITECTURE.md."""

from __future__ import annotations

SAMPLE_RATE_HZ = 16_000
MIN_DURATION_MS = 8_000
MAX_DURATION_MS = 12_000
TARGET_DURATION_MS = 10_000

N_FFT = 400  # 25 ms at 16 kHz
HOP_LENGTH = 160  # 10 ms at 16 kHz
N_MELS = 128
MEL_FMIN = 80.0
MEL_FMAX = 4_000.0

SPECTROGRAM_TIME_FRAMES = 256
MODEL_INPUT_SHAPE = (N_MELS, SPECTROGRAM_TIME_FRAMES, 1)

ALLOWED_LABELS = ("hunger", "discomfort", "fussiness")
LABEL_TO_INDEX = {label: index for index, label in enumerate(ALLOWED_LABELS)}
INDEX_TO_LABEL = {index: label for label, index in LABEL_TO_INDEX.items()}

# Donate-a-Cry cleaned corpus folder names -> BabySense taxonomy
DONATEACRY_LABEL_MAP: dict[str, str] = {
    "hungry": "hunger",
    "belly_pain": "discomfort",
    "discomfort": "discomfort",
    "burping": "fussiness",
    "tired": "fussiness",
}

DONATEACRY_LICENSE = "ODbL-1.0"
DONATEACRY_SOURCE = "donate-a-cry"
DONATEACRY_CONSENT = "yes"  # Crowd-contributed with contributor tagging

# Hugging Face mahmudulhasan01/baby_crying_sound folder names -> BabySense taxonomy
HF_BABY_CRYING_SOUND_LABEL_MAP: dict[str, str] = {
    "hungry": "hunger",
    "discomfort": "discomfort",
    "belly pain": "discomfort",
    "burping": "fussiness",
    "tired": "fussiness",
    "cold_hot": "discomfort",
}
HF_BABY_CRYING_SOUND_LICENSE = "unknown-verify-commercial"
HF_BABY_CRYING_SOUND_SOURCE = "baby_crying_sound_hf"
HF_BABY_CRYING_SOUND_CONSENT = "yes"

# Kaggle sources currently cached in this repository are useful for cry/non-cry
# quality work, but do not provide the three care-need labels required by this
# classifier. They must remain excluded until an auditable label mapping exists.
KAGGLE_INFANT_CRY_DATASET_SOURCE = "kaggle-infant-cry-dataset"
KAGGLE_INFANT_CRY_DATASET_LICENSE = "MIT"
KAGGLE_INFANT_CRY_DATASET_CONSENT = "unknown"
KAGGLE_INFANT_CRY_DATASET_POLICY = "exclude-unmapped-binary-cry-label"

FEATURE_SCHEMA_VERSION = "logmel-v2-active-window"
PREPROCESSING_VERSION = "preprocess-v1"
