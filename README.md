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
  (`mobilenetv3_small_cry_v9`, gate status `poc-only`), preceded by two
  independent open-set gates: a pitch-based `CryAcousticGate` that needs no
  model and the learned `cry_gate_v1` (test cry recall 0.967, non-cry
  rejection 1.00).
- Everything derived from a recording — analysis history, feedback, the sync
  queue — encrypted in `FlutterSecureStorage` alongside the user and baby
  profile, with a bounded retention window (7/30/90 days, default 30) and a
  confirmed "delete all my data" flow. See `docs/PRIVACY_AND_KVKK.md`.
- Offline sync queue that retries when the app returns to the foreground.
- FastAPI backend scaffold with Keycloak, PostgreSQL migrations, Celery worker
  and bounded-context routers.
- ML training pipeline with manifest validation, calibration, TFLite export
  gates and post-quantisation verification (`ml/`).

## Model performance

Measured on the baby-disjoint test split of 63 clips with
`python scripts/verify_tflite.py --config configs/baseline_v9.yaml`.
Coverage is the share of clips the model answers instead of abstaining.

| Artefact | Coverage | Accuracy | Macro F1 |
|---|---|---|---|
| Keras checkpoint (v9) | 100% | - | 0.767 |
| Shipped int8 TFLite (v9) | 100% | 81.0% | 0.471 |

**The shipped model fails the repository's own quantisation gate.** int8
conversion costs 0.295 macro F1 against a 0.10 budget, so
`scripts/verify_tflite.py` exits non-zero on the artefact that is in
`assets/models/`. Treat every number above as a research POC and nothing else.
Fixing it means quantisation-aware training or a float16 export, not more
tuning of the current split.

Per-class F1 on the shipped model: hunger 0.90, discomfort 0.18,
fussiness 0.33. Accuracy looks respectable only because 52 of the 63 test
clips are `hunger`; the minority classes have 6 and 5 clips, which is far too
few for the macro figure to mean much either way.

These numbers come from parent-reported labels across a corpus dominated by
one class. That is not enough data for any release-grade claim.

## What is not yet implemented

- Release-grade model quality. Reaching ~80% macro F1 needs substantially more
  `discomfort` and `fussiness` data, not further tuning of the current split.
- A shipped export that passes its own quantisation gate (see above).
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
