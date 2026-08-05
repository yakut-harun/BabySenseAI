# BabySense AI FastAPI Backend

## Run locally

```bash
cp .env.example .env
docker compose up --build
```

On Windows without Docker, bootstrap PostgreSQL and apply migrations:

```powershell
.\scripts\setup_local_postgres.ps1
Copy-Item .env.example .env
# Set DATABASE_URL=postgresql+asyncpg://babysense:babysense@localhost:5433/babysense
python -m uvicorn apps.api.main:app --reload
```

- Swagger: `http://localhost:8000/docs`
- ReDoc: `http://localhost:8000/redoc`
- Keycloak: `http://localhost:8080` (`admin` / `admin`)

The mobile client uses Keycloak Authorization Code + PKCE. The API does not issue
password or refresh tokens: it validates short-lived access tokens through the
realm JWKS endpoint, while Keycloak owns refresh-token rotation and revocation.

## Layers

Each bounded context follows this inward dependency direction:

`presentation → application → domain ← infrastructure`

- `presentation`: FastAPI routers, WebSockets and Pydantic boundary validation.
- `application`: use cases, authorization policies and outbound ports.
- `domain`: aggregates and business invariants without FastAPI, SQLAlchemy or Celery imports.
- `infrastructure`: persistence, broker, cache, Keycloak, storage and provider adapters.

## Security and privacy

- RBAC comes from Keycloak roles; ABAC requires matching family/child scope and consent.
- `Idempotency-Key` is required on retryable commands once command handlers are wired.
- API logs/audit metadata redact tokens, credentials, raw audio and feature tensors.
- On-device analysis sends only safe result metadata. Cloud analysis is denied without
  separate `cloud_analysis_consent_ids` token claim; raw media belongs in scoped object
  storage uploads, not FastAPI request bodies.
- Alerts carry IDs over push/WebSocket; the client retrieves authorized details separately.

## Async delivery

Command transactions persist aggregate changes and an `outbox` record together. The
Celery publisher delivers versioned events at least once; consumers use `inbox` event
deduplication. Retries use exponential backoff with jitter, and exhausted work is routed
to a named dead-letter queue.
