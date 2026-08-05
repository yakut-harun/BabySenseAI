# BabySense AI

Privacy-first Flutter MVP for Turkish-speaking caregivers. The product boundary
is intentional: it offers non-diagnostic, local, probabilistic suggestions and
always prioritises red-flag escalation.

## What is implemented

- Turkish MVP experience with result history, feedback, safety copy and a
  separate optional research toggle.
- Real microphone capture (16 kHz mono PCM) with an 8–12 second quality gate.
- Local persistence via SharedPreferences for onboarding, profile, settings and
  analysis history (not encrypted yet).
- A local-analysis service that returns honest `uncertain` results until a
  validated TFLite model passes the ML deployment gate.
- FastAPI backend scaffold with Keycloak, PostgreSQL migrations, Celery worker
  and bounded-context routers.
- ML training pipeline with manifest validation, calibration and TFLite export
  gates (`ml/`).

## What is not yet implemented

- Validated on-device TFLite inference in Flutter (current model gate:
  `not-deployable`).
- Encrypted persistent storage and backend sync.
- Production command handlers wired end-to-end (backend routes are mostly stubs).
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

Improved training config (ImageNet init, focal loss, augmentation):

```bash
python training/train.py --config configs/baseline_v2.yaml
python training/evaluate.py --config configs/baseline_v2.yaml
```

## Architecture

See `docs/SOFTWARE_ARCHITECTURE.md` for the reference design: Clean Architecture,
DDD, MVVM, repository pattern, DI, and mobile–backend communication.

## Before public beta

Follow `docs/BETA_RELEASE_GATE.md`, obtain clinical wording review, and replace
demo/uncertain flows only after the model gate in `ml/README.md` has passed.
