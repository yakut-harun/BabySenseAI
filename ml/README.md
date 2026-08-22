# Model POC gate

This directory contains the BabySense AI training pipeline: dataset download,
preprocessing, manifest validation, model training, evaluation and TFLite export.

## Quick start

From the repository root:

```bash
cd ml
python -m venv .venv

# Windows
.venv\Scripts\activate

# macOS / Linux
source .venv/bin/activate

pip install -r requirements.txt
python run_pipeline.py
```

Partial runs:

```bash
python scripts/download_datasets.py
python scripts/preprocess.py
python scripts/build_manifest.py
python training/train.py
python training/evaluate.py
python training/export_tflite.py
```

Stop before training:

```bash
python run_pipeline.py --skip-train
```

## Pipeline stages

| Stage | Script | Output |
|---|---|---|
| Download | `scripts/download_datasets.py` | `data/raw/donateacry/` |
| Audit | `scripts/audit_datasets.py` | `data/reports/dataset_audit.json` |
| Preprocess | `scripts/preprocess.py` | `data/processed/` (16 kHz mono WAV) |
| Manifest | `scripts/build_manifest.py` | `data/manifests/v1_manifest.csv` |
| Train | `training/train.py` | `models/checkpoints/best.keras` |
| Evaluate | `training/evaluate.py` | `models/checkpoints/evaluation_report.json` |
| Export | `training/export_tflite.py` | `models/export/<model_name>.tflite` |
| Verify export | `scripts/verify_tflite.py` | `models/checkpoints/tflite_verification.json` |
| Dart parity | `scripts/check_dart_parity.py` | `data/reports/dart_parity.json` |

The audit is a hard admission boundary: datasets without a verified mapping to
the three care-need labels are reported and excluded. In particular, the cached
`infant-cry-dataset` is a cry/non-cry corpus, so it is not valid training data
for `hunger`, `discomfort`, or `fussiness`.

## Dataset (POC)

**Donate-a-Cry** ([GitHub](https://github.com/gveres/donateacry-corpus)) — ODbL license.
Verify commercial use with legal review before public release.

Label mapping:

| Source folder | BabySense label |
|---|---|
| `hungry` | hunger |
| `belly_pain`, `discomfort` | discomfort |
| `burping`, `tired` | fussiness |

## Multi-window inference: measured, not shipped

The app records ten seconds and the model consumes 2.56 of them, so scoring
several windows of one clip and averaging looks like free accuracy. It is not.

`scripts/eval_window_voting.py` scores the exported int8 file on the
baby-disjoint test split twice, once on the most energetic window alone and
once with windowing, and reproduces `verify_tflite.py` exactly on the
single-window path. Every aggregation rule loses:

| Rule | Coverage | Accuracy | Macro F1 |
|---|---|---|---|
| single window (shipped) | 100% | 81.0% | 0.471 |
| mean of windows | 100% | 79.4% | 0.405 |
| most confident window | 100% | 76.2% | 0.399 |
| mean of top two windows | 100% | 76.2% | 0.399 |
| confidence-weighted mean | 100% | 77.8% | 0.402 |

The windows agree with each other (1 split vote in 63 clips), so this is not
noisy voting. `most confident window` scoring worst is the tell: the model is
confidently wrong on the quieter windows. That follows directly from
`training/features.py`, which always crops the most energetic window, so a
non-peak crop is something the model has never been trained on.

The fix belongs in training, not on the device: crop at a random offset during
training so every part of a clip is seen. Until that lands,
`CaptureAudioAnalysisService.windowCount` stays at 1. The Dart side is already
written, so raising that number is the entire device-side change afterwards.

Reproduce with:

```bash
python scripts/eval_window_voting.py --strategy mean
python scripts/eval_window_voting.py --strategy max-confidence
```

## Gates

1. `python validate_manifest.py data/manifests/v1_manifest.csv` — consent, license, baby-disjoint split.
2. Independent test metrics and model card before copying any model to `assets/models/`.
3. Clinical safety review of Turkish copy before public beta.
4. `models/checkpoints/deployment_gate.json` must permit the POC export. A
   blocked gate means no TFLite model is produced.

## Target experiment

- Input: 16 kHz, mono, 8–12 second clips (7 s Donate-a-Cry clips padded to 8 s).
- Features: log-Mel spectrogram (128 bands, 25 ms / 10 ms).
- Model: MobileNetV3-small baseline.
- Labels: `hunger`, `discomfort`, `fussiness`.
- Deployment: int8-quantized TFLite with metadata sidecar.

## Current result (`configs/baseline_v8.yaml`)

Baby-disjoint test split, 64 clips. Coverage is the share of clips answered
rather than abstained.

| Artefact | Coverage | Accuracy | Macro F1 |
|---|---|---|---|
| Keras checkpoint | 93.8% | 76.7% | 0.719 |
| Shipped int8 TFLite | 82.8% | 71.7% | 0.709 |

`discomfort` is the bottleneck at 0.44 recall; it is mostly confused with
`hunger`. The dataset holds only 91 discomfort and 40 fussiness clips, so further
gains need more data rather than more tuning — tuning against a 64-clip test
split just overfits it.

Two mistakes are worth knowing about, because both produced numbers that looked
plausible while being wrong:

- MobileNetV3 ships an internal `Rescaling(1/127.5, -1)` layer that assumes
  `[0, 255]` input. Feeding the `[0, 1]` log-Mel squashed every input into
  `[-1, -0.992]`, so the model learned nothing and predicted `hunger` for every
  clip at 0.245 macro F1. `training/train.py` now disables that layer and scales
  explicitly.
- Unfreezing the backbone on this little data drove training accuracy to 0.98
  while validation macro F1 fell from 0.71 to 0.57, so `baseline_v8.yaml` keeps
  the backbone frozen for almost the whole run.

No model may be added to Flutter `assets/models/` unless evaluation gates pass and
`docs/BETA_RELEASE_GATE.md` requirements are met.

## Reports

- `data/reports/dataset_audit.json`: label/provenance admission report.
- `models/checkpoints/training_run.json`: reproducibility metadata and split counts.
- `models/checkpoints/evaluation_report.json`: calibrated threshold, coverage,
  macro F1, confusion matrix and calibration error.
- `models/checkpoints/deployment_gate.json`: POC-only / not-deployable decision.

Run these commands on Windows after activating `.venv`:

```powershell
python scripts/audit_datasets.py
python run_pipeline.py --skip-download
```

This is a research POC. It does not diagnose pain, illness, or an emergency.
