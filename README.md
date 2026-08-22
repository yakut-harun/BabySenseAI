# BabySense AI

Privacy-first Flutter MVP for Turkish-speaking caregivers. The product boundary
is intentional: it offers non-diagnostic, local, probabilistic suggestions and
always prioritises red-flag escalation.

## What is implemented

- Turkish MVP experience with result history, feedback, safety copy and a
  separate optional research toggle.
- Real microphone capture (16 kHz mono PCM) with an 8–12 second quality gate.
- On-device log-Mel extraction that matches the training pipeline (correlation
  1.0000 against librosa, see `ml/scripts/check_dart_parity.py`).
- On-device TFLite inference with temperature scaling and abstention
  (`mobilenetv3_small_cry_v8`, gate status `poc-only`).
- Local persistence for onboarding, settings and analysis history; user and baby
  profile are kept in `FlutterSecureStorage`.
- Offline sync queue that retries when the app returns to the foreground.
- FastAPI backend scaffold with Keycloak, PostgreSQL migrations, Celery worker
  and bounded-context routers.
- ML training pipeline with manifest validation, calibration, TFLite export
  gates and post-quantisation verification (`ml/`).

## Model performance

Measured on a baby-disjoint test split of 64 clips (`ml/models/checkpoints_v8/`).
Coverage is the share of clips the model answers instead of abstaining.

| Artefact | Coverage | Accuracy | Macro F1 |
|---|---|---|---|
| Keras checkpoint | 93.8% | 76.7% | 0.719 |
| Shipped int8 TFLite | 82.8% | 71.7% | 0.709 |

Per-class F1 on the shipped model: hunger 0.78, discomfort 0.55, fussiness 0.80.
`discomfort` is the weak class — recall is 0.44 because it is most often confused
with `hunger`.

These numbers come from 441 clips total (310 hunger, 91 discomfort, 40
fussiness) with parent-reported labels. That is far too little data for a
release-grade claim; treat the model as a research POC.

## What is not yet implemented

- Release-grade model quality. Reaching ~80% macro F1 needs substantially more
  `discomfort` and `fussiness` data, not further tuning of the current split.
- Encrypted analysis history (only user and baby profile are encrypted).
- Production command handlers wired end-to-end (backend routes are mostly stubs).
- Voice-activity detection and best-segment selection.
- Public beta release (see `docs/BETA_RELEASE_GATE.md`).

## Run the mobile app

```bash
flutter pub get
flutter test
flutter run
```

## Run the backend

```bash
cd backend
cp .env.example .env
docker compose up --build
```

Windows without Docker:

```powershell
cd backend
.\scripts\setup_local_postgres.ps1
Copy-Item .env.example .env
python -m uvicorn apps.api.main:app --reload
```

## Run the ML pipeline

```bash
cd ml
python -m venv .venv
.venv\Scripts\activate   # Windows
pip install -r requirements.txt
python run_pipeline.py
```

Current best configuration (ImageNet init, focal loss, SpecAugment, balanced
oversampling, frozen backbone):

```bash
python training/train.py --config configs/baseline_v8.yaml
python training/evaluate.py --config configs/baseline_v8.yaml
python training/export_tflite.py --config configs/baseline_v8.yaml
python scripts/verify_tflite.py --config configs/baseline_v8.yaml
```

Two checks guard the on-device path and are worth running after any change to
feature extraction:

```bash
python scripts/check_dart_parity.py   # Dart extractor vs librosa
python scripts/verify_tflite.py       # shipped .tflite vs Keras checkpoint
```

## Architecture

See `docs/SOFTWARE_ARCHITECTURE.md` for the reference design: Clean Architecture,
DDD, MVVM, repository pattern, DI, and mobile–backend communication.

## Before public beta

Follow `docs/BETA_RELEASE_GATE.md`, obtain clinical wording review, and replace
demo/uncertain flows only after the model gate in `ml/README.md` has passed.
