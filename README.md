# BabySense AI

Privacy-first Flutter MVP for Turkish-speaking caregivers. The app answers one
question — *is that an infant crying?* — entirely on the device, and refuses to
answer the one it cannot: *why?* The product boundary is intentional and
evidence-led; see `docs/MODEL_CARD.md` for why the care-need classifier is
switched off.

## What is implemented

- Turkish, account-free local setup with an editable baby profile.
- Encrypted care diary for feeding, diapers, sleep and notes, with daily totals,
  past timestamps, filters and deletion. Sleep timers survive app restarts.
- Result history, feedback, recording-quality details and safety guidance.
- Live microphone level, recording countdown and cancellation. Cancelled
  recordings do not enter history; PCM buffers are cleared after processing.
- Simulated monitoring, notifications and Premium are no longer in navigation.
- Real microphone capture (16 kHz mono PCM) with an 8–12 second quality gate.
- On-device log-Mel extraction that matches the training pipeline (correlation
  1.0000 against librosa, see `ml/scripts/check_dart_parity.py`).
- On-device cry detection: a pitch-based `CryAcousticGate` that needs no model,
  followed by the learned `cry_gate_v1` (accuracy 0.975, cry recall 0.967,
  non-cry rejection 1.00). This is the app's answer.
- The care-need classifier (`mobilenetv3_small_cry_v9`) is present but disabled.
  It performs at the majority-class baseline on this corpus, so the app stops at
  cry detection rather than naming a need.
- Everything derived from a recording — analysis history, feedback, the sync
  queue — encrypted in `FlutterSecureStorage` alongside the user and baby
  profile, with a bounded retention window (7/30/90 days, default 30) and a
  confirmed "delete all my data" flow. See `docs/PRIVACY_AND_KVKK.md`.
- Backend sync is opt-in at build time (USE_BACKEND_AUTH=true); the default
  application runs locally without a server or a fabricated account.
- FastAPI backend scaffold with Keycloak, PostgreSQL migrations, Celery worker
  and bounded-context routers.
- ML training pipeline with manifest validation, calibration, TFLite export
  gates and post-quantisation verification (`ml/`).

## Model performance

Full detail and reproduction steps: `docs/MODEL_CARD.md`.

**Cry detection — shipped.** `cry_gate_v1` on its held-out split: accuracy
0.975, cry recall 0.967 (146/151), non-cry rejection 1.00 (49/49).

**Care-need classification — disabled.** 5-fold cross-validation grouped by
baby over 398 clips:

| Model | Macro F1 | 95% CI | Accuracy |
|---|---|---|---|
| YAMNet + linear head | 0.325 | 0.290 – 0.379 | 78.4% |
| MobileNetV3-Small (shipped architecture) | 0.309 | — | 86.2% |
| **Always predict `hunger`** | **~0.317** | — | **90.7%** |

Both are at or below the majority-class baseline: `fussiness` is never
predicted and `discomfort` is never correct. Abstention does not rescue it —
macro F1 is flat from 100% coverage down to 31%. The cause is the corpus, not
the model: of the 398 clips with verifiable infant identity, 361 are hunger,
leaving 26 discomfort and 11 fussiness clips that can ever be scored.

The single-split number reported by `scripts/verify_tflite.py` (macro F1 0.471
on 63 clips) answers a different question — whether the export is faithful to
the checkpoint, which it is, to three decimal places. It is not a quality
figure and should not be quoted as one.

## What is not yet implemented

- Care-need classification of any kind. It needs hundreds more `discomfort` and
  `fussiness` clips *with recorded infant identity*, not further tuning: the
  minority clips this corpus does have mostly sit in an unknown-identity pool
  that can train but can never be evaluated.
- Multi-window inference. The device code is written and tested, but scoring
  several windows measurably *lowers* macro F1 with the current model, so
  `windowCount` stays at 1. `ml/README.md` has the numbers and the reason.
- Production command handlers beyond the on-device result endpoint: the
  family, monitoring, alerting, device and reporting routers are still stubs,
  so there is no baby registration and therefore no full round trip yet.
- The SQL prediction adapter is only exercised against a real PostgreSQL; the
  router tests use an in-memory repository.
- Public beta release (see `docs/BETA_RELEASE_GATE.md`).

## Run the mobile app

```bash
flutter pub get
flutter test
flutter run
```

Android emulator verification:

```bash
flutter test integration_test/daily_use_test.dart -d emulator-5554
```

The integration test loads the real TFLite interpreter and verifies a diary
entry against native encrypted storage. It preserves existing emulator data.
Implementation checklist: `docs/IMPLEMENTATION_TODO.md`.

The backend has its own suite, and one Flutter test guards the payload fixture
the backend contract test reads:

```bash
cd backend && python -m pytest
```

After changing the request body the app sends, regenerate that fixture:

```bash
dart run tool/dump_sync_contract_fixture.dart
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
python training/train.py --config configs/baseline_v9.yaml
python training/evaluate.py --config configs/baseline_v9.yaml
python training/export_tflite.py --config configs/baseline_v9.yaml
python scripts/verify_tflite.py --config configs/baseline_v9.yaml
```

Three checks guard the on-device path and are worth running after any change to
feature extraction or to the inference rule:

```bash
python scripts/check_dart_parity.py     # Dart extractor vs librosa
python scripts/verify_tflite.py         # shipped .tflite vs Keras checkpoint
python scripts/eval_window_voting.py    # single window vs multi-window voting
```

## Architecture

See `docs/SOFTWARE_ARCHITECTURE.md` for the reference design: Clean Architecture,
DDD, MVVM, repository pattern, DI, and mobile–backend communication.

## Before public beta

Follow `docs/BETA_RELEASE_GATE.md`, obtain clinical wording review, and replace
demo/uncertain flows only after the model gate in `ml/README.md` has passed.
