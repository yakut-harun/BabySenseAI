# BabySense AI Database Architecture

The PostgreSQL schema is a transactional store for the modular FastAPI
monolith. It is tenant-scoped by `family_id` and supports the documented
event-driven flow without placing raw audio or feature tensors in the database.

## ER diagram

```mermaid
erDiagram
    users ||--o{ family_members : belongs_to
    families ||--o{ family_members : has
    families ||--o{ babies : owns
    users ||--o{ consents : grants
    babies o|--o{ consents : scopes
    families ||--o{ subscriptions : subscribes
    families ||--o{ devices : owns
    devices ||--o{ device_capabilities : declares
    devices ||--o{ device_assignments : assigned_by
    babies ||--o{ device_assignments : receives
    families ||--o{ monitoring_sessions : scopes
    babies ||--o{ monitoring_sessions : monitored_in
    monitoring_sessions ||--o{ observations : captures
    babies ||--o{ observations : has
    observations ||--o{ audio_records : optionally_links
    consents ||--o{ audio_records : authorizes
    observations ||--o{ analysis_jobs : triggers
    analysis_jobs ||--o{ predictions : produces
    model_versions ||--o{ predictions : creates
    predictions ||--o{ alerts : may_raise
    alerts ||--o{ alert_acknowledgements : acknowledged_by
    alerts ||--o{ notifications : delivers
    predictions ||--o{ feedback : receives
    datasets ||--o{ training_runs : trains
    training_runs o|--o| model_versions : outputs
    model_versions ||--o{ telemetry : aggregates
    users ||--o{ audit_log : acts_in
```

## Context ownership

| Schema | Core tables | Ownership |
|---|---|---|
| `identity` | `users`, `families`, `family_members`, `babies`, `consents`, `subscriptions` | Identity & Family |
| `device_management` | `devices`, `device_capabilities`, `device_assignments` | Device Management |
| `monitoring` | `monitoring_sessions`, `observations`, `audio_records` | Baby Monitoring |
| `ai_platform` | `analysis_jobs`, `predictions`, `model_versions`, `datasets`, `training_runs`, `telemetry`, `feedback` | AI Analysis and MLOps |
| `alerting` | `alerts`, `alert_acknowledgements`, `notifications` | Alerting |
| `platform` | `audit_log`, `outbox_events`, `inbox_events`, `idempotency_records`, `data_deletion_requests` | Cross-cutting infrastructure |

## Relationships and constraints

- `families` is the tenant root. Tables carrying `family_id` must be filtered by
  the authenticated Keycloak family claim before query execution.
- `family_members` supplies per-family roles. A revoked membership remains for
  audit but no longer grants access.
- A device belongs to one family; `device_assignments` makes its baby attachment
  time-bounded and prevents two active baby assignments for one device.
- Observations and their referring tables use `(id, observed_at)` because
  `observations` is partitioned by event time. This preserves physical foreign
  keys across partitions.
- A cloud analysis job needs an active, separately granted consent. An
  `audio_records` row is a storage reference only, never media bytes.
- `predictions` store non-diagnostic labels and abstention. `alerts` are
  policy-gated risk signals, not medical diagnoses.
- Training lineage connects dataset manifest → training run → model version.
  Registry promotion remains an application approval workflow.

## Data classification and retention

| Data | Storage | Policy |
|---|---|---|
| User/account data | `identity` | Soft-delete, then deletion-request workflow |
| Baby profile and family membership | `identity` | Tenant-scoped; soft-delete where supported |
| Raw cry audio | Not stored | Device memory by default; discard after inference |
| Consent-gated cloud audio | Object storage only | `audio_records` holds key/checksum and `retention_until` |
| Prediction and alert metadata | `ai_platform`, `alerting` | Keep only under product retention policy; user deletion is auditable |
| Feedback comment | Encrypted byte column | Access-controlled and soft-deletable |
| Telemetry | `ai_platform.telemetry` | Aggregate-only; no identifier fields or raw features |
| Audit records | `platform.audit_log` | Append-only and separately retained under legal policy |

## Indexing and partitions

Partial indexes target active memberships, subscriptions, device assignments,
open alerts and unpublished outbox events. JSONB GIN indexing is limited to
observation metadata to avoid indiscriminate indexing of sensitive data.

The event-heavy monitoring, notification, telemetry and audit tables are
partitioned monthly. See [database/README.md](../database/README.md) for
maintenance and migration instructions.
