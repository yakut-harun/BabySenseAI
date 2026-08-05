-- BabySense AI PostgreSQL 16+ initial schema.
-- Raw audio, feature tensors, tokens and credentials are intentionally excluded.

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS citext;

CREATE SCHEMA IF NOT EXISTS identity;
CREATE SCHEMA IF NOT EXISTS device_management;
CREATE SCHEMA IF NOT EXISTS monitoring;
CREATE SCHEMA IF NOT EXISTS alerting;
CREATE SCHEMA IF NOT EXISTS ai_platform;
CREATE SCHEMA IF NOT EXISTS platform;

CREATE TYPE identity.family_member_role AS ENUM ('owner', 'parent', 'caregiver', 'viewer');
CREATE TYPE identity.consent_type AS ENUM ('microphone', 'cloud_analysis', 'research', 'analytics', 'marketing');
CREATE TYPE identity.consent_status AS ENUM ('granted', 'withdrawn', 'expired');
CREATE TYPE identity.subscription_status AS ENUM ('trialing', 'active', 'past_due', 'cancelled', 'expired');
CREATE TYPE device_management.device_status AS ENUM ('unpaired', 'active', 'offline', 'retired', 'revoked');
CREATE TYPE monitoring.session_status AS ENUM ('scheduled', 'active', 'paused', 'completed', 'cancelled');
CREATE TYPE monitoring.observation_source AS ENUM ('device', 'mobile', 'manual', 'cloud_worker');
CREATE TYPE monitoring.audio_storage_mode AS ENUM ('cloud_consent_required', 'research_consent_required');
CREATE TYPE ai_platform.analysis_status AS ENUM ('queued', 'running', 'completed', 'failed', 'cancelled');
CREATE TYPE ai_platform.prediction_label AS ENUM ('hunger', 'discomfort', 'fussiness', 'uncertain');
CREATE TYPE ai_platform.confidence_band AS ENUM ('low', 'medium', 'high');
CREATE TYPE ai_platform.model_stage AS ENUM ('candidate', 'staging', 'production', 'archived', 'rejected', 'rolled_back');
CREATE TYPE ai_platform.training_status AS ENUM ('queued', 'running', 'succeeded', 'failed', 'cancelled');
CREATE TYPE alerting.alert_severity AS ENUM ('info', 'low', 'medium', 'high', 'critical');
CREATE TYPE alerting.alert_status AS ENUM ('open', 'acknowledged', 'resolved', 'dismissed', 'expired');
CREATE TYPE alerting.notification_channel AS ENUM ('push', 'websocket', 'email', 'sms');
CREATE TYPE alerting.notification_status AS ENUM ('queued', 'sent', 'delivered', 'failed', 'suppressed');
CREATE TYPE platform.deletion_request_status AS ENUM ('requested', 'in_progress', 'completed', 'rejected', 'cancelled');

CREATE TABLE identity.users (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    external_auth_subject text NOT NULL UNIQUE,
    email citext NOT NULL,
    display_name text NOT NULL CHECK (char_length(display_name) BETWEEN 1 AND 120),
    locale text NOT NULL DEFAULT 'tr-TR',
    timezone text NOT NULL DEFAULT 'Europe/Istanbul',
    last_login_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    version integer NOT NULL DEFAULT 1 CHECK (version > 0)
);

CREATE TABLE identity.families (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 120),
    billing_email citext,
    region_code text NOT NULL DEFAULT 'TR' CHECK (region_code ~ '^[A-Z]{2}$'),
    created_by_user_id uuid NOT NULL REFERENCES identity.users(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    version integer NOT NULL DEFAULT 1 CHECK (version > 0)
);

CREATE TABLE identity.family_members (
    family_id uuid NOT NULL REFERENCES identity.families(id),
    user_id uuid NOT NULL REFERENCES identity.users(id),
    role identity.family_member_role NOT NULL,
    joined_at timestamptz NOT NULL DEFAULT now(),
    invited_by_user_id uuid REFERENCES identity.users(id),
    revoked_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (family_id, user_id),
    CHECK (revoked_at IS NULL OR revoked_at >= joined_at)
);

CREATE TABLE identity.babies (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id uuid NOT NULL REFERENCES identity.families(id),
    display_name text NOT NULL CHECK (char_length(display_name) BETWEEN 1 AND 120),
    birth_date date,
    sex_at_birth text CHECK (sex_at_birth IN ('female', 'male', 'unspecified', 'not_disclosed')),
    notes_encrypted bytea,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    version integer NOT NULL DEFAULT 1 CHECK (version > 0)
);

CREATE TABLE identity.consents (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id uuid NOT NULL REFERENCES identity.families(id),
    user_id uuid NOT NULL REFERENCES identity.users(id),
    baby_id uuid REFERENCES identity.babies(id),
    consent_type identity.consent_type NOT NULL,
    purpose text NOT NULL CHECK (char_length(purpose) BETWEEN 1 AND 500),
    policy_version text NOT NULL CHECK (char_length(policy_version) <= 80),
    status identity.consent_status NOT NULL,
    granted_at timestamptz,
    withdrawn_at timestamptz,
    expires_at timestamptz,
    proof_reference text,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    version integer NOT NULL DEFAULT 1 CHECK (version > 0),
    CHECK ((status = 'granted' AND granted_at IS NOT NULL AND withdrawn_at IS NULL)
        OR (status = 'withdrawn' AND withdrawn_at IS NOT NULL)
        OR status = 'expired'),
    CHECK (expires_at IS NULL OR granted_at IS NULL OR expires_at >= granted_at)
);

CREATE TABLE identity.subscriptions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id uuid NOT NULL REFERENCES identity.families(id),
    provider text NOT NULL CHECK (char_length(provider) <= 80),
    provider_subscription_id text NOT NULL,
    plan_code text NOT NULL CHECK (char_length(plan_code) <= 80),
    status identity.subscription_status NOT NULL,
    current_period_start timestamptz,
    current_period_end timestamptz,
    cancel_at_period_end boolean NOT NULL DEFAULT false,
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    version integer NOT NULL DEFAULT 1 CHECK (version > 0),
    UNIQUE (provider, provider_subscription_id),
    CHECK (current_period_end IS NULL OR current_period_start IS NULL OR current_period_end > current_period_start)
);

CREATE TABLE device_management.devices (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id uuid NOT NULL REFERENCES identity.families(id),
    hardware_serial text NOT NULL UNIQUE,
    device_type text NOT NULL CHECK (char_length(device_type) <= 80),
    firmware_version text,
    status device_management.device_status NOT NULL DEFAULT 'unpaired',
    paired_at timestamptz,
    last_seen_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    version integer NOT NULL DEFAULT 1 CHECK (version > 0)
);

CREATE TABLE device_management.device_capabilities (
    device_id uuid NOT NULL REFERENCES device_management.devices(id),
    capability_code text NOT NULL CHECK (capability_code ~ '^[a-z][a-z0-9_]{1,79}$'),
    capability_version text NOT NULL DEFAULT '1',
    configuration jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (device_id, capability_code)
);

CREATE TABLE device_management.device_assignments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    device_id uuid NOT NULL REFERENCES device_management.devices(id),
    baby_id uuid NOT NULL REFERENCES identity.babies(id),
    assigned_by_user_id uuid NOT NULL REFERENCES identity.users(id),
    assigned_at timestamptz NOT NULL DEFAULT now(),
    unassigned_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (unassigned_at IS NULL OR unassigned_at > assigned_at)
);

CREATE TABLE monitoring.monitoring_sessions (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    family_id uuid NOT NULL REFERENCES identity.families(id),
    baby_id uuid NOT NULL REFERENCES identity.babies(id),
    device_id uuid REFERENCES device_management.devices(id),
    started_by_user_id uuid REFERENCES identity.users(id),
    status monitoring.session_status NOT NULL DEFAULT 'scheduled',
    started_at timestamptz,
    ended_at timestamptz,
    correlation_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    version integer NOT NULL DEFAULT 1 CHECK (version > 0),
    PRIMARY KEY (id, created_at),
    CHECK (ended_at IS NULL OR started_at IS NULL OR ended_at >= started_at)
) PARTITION BY RANGE (created_at);

CREATE TABLE monitoring.monitoring_sessions_default
    PARTITION OF monitoring.monitoring_sessions DEFAULT;

CREATE TABLE monitoring.observations (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    observed_at timestamptz NOT NULL DEFAULT now(),
    family_id uuid NOT NULL REFERENCES identity.families(id),
    baby_id uuid NOT NULL REFERENCES identity.babies(id),
    session_id uuid,
    session_created_at timestamptz,
    device_id uuid REFERENCES device_management.devices(id),
    source monitoring.observation_source NOT NULL,
    observation_type text NOT NULL CHECK (char_length(observation_type) <= 80),
    payload jsonb NOT NULL DEFAULT '{}'::jsonb,
    correlation_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (id, observed_at),
    FOREIGN KEY (session_id, session_created_at) REFERENCES monitoring.monitoring_sessions(id, created_at),
    CHECK ((session_id IS NULL) = (session_created_at IS NULL))
) PARTITION BY RANGE (observed_at);

-- The default partition makes the initial migration safe before scheduled partitions exist.
CREATE TABLE monitoring.observations_default
    PARTITION OF monitoring.observations DEFAULT;

CREATE TABLE monitoring.audio_records (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    observation_id uuid NOT NULL,
    observation_at timestamptz NOT NULL,
    consent_id uuid NOT NULL REFERENCES identity.consents(id),
    storage_mode monitoring.audio_storage_mode NOT NULL,
    object_key text NOT NULL,
    object_checksum char(64) NOT NULL CHECK (object_checksum ~ '^[a-f0-9]{64}$'),
    content_type text NOT NULL CHECK (char_length(content_type) <= 120),
    byte_size bigint NOT NULL CHECK (byte_size > 0),
    recorded_at timestamptz NOT NULL,
    retention_until timestamptz NOT NULL,
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (observation_id, observation_at) REFERENCES monitoring.observations(id, observed_at),
    UNIQUE (object_key),
    CHECK (retention_until >= recorded_at)
);

CREATE TABLE ai_platform.model_versions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    model_name text NOT NULL CHECK (char_length(model_name) <= 120),
    version text NOT NULL CHECK (char_length(version) <= 80),
    stage ai_platform.model_stage NOT NULL DEFAULT 'candidate',
    runtime text NOT NULL CHECK (runtime IN ('tflite', 'cloud')),
    feature_schema_version text NOT NULL CHECK (char_length(feature_schema_version) <= 80),
    artifact_uri text NOT NULL,
    artifact_checksum char(64) NOT NULL CHECK (artifact_checksum ~ '^[a-f0-9]{64}$'),
    min_app_version text,
    model_card_uri text,
    release_notes text,
    approved_at timestamptz,
    archived_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    version_number integer NOT NULL DEFAULT 1 CHECK (version_number > 0),
    UNIQUE (model_name, version)
);

CREATE TABLE ai_platform.analysis_jobs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    observation_id uuid NOT NULL,
    observation_at timestamptz NOT NULL,
    family_id uuid NOT NULL REFERENCES identity.families(id),
    baby_id uuid NOT NULL REFERENCES identity.babies(id),
    consent_id uuid NOT NULL REFERENCES identity.consents(id),
    media_checksum char(64) NOT NULL CHECK (media_checksum ~ '^[a-f0-9]{64}$'),
    status ai_platform.analysis_status NOT NULL DEFAULT 'queued',
    requested_model_version_id uuid REFERENCES ai_platform.model_versions(id),
    started_at timestamptz,
    completed_at timestamptz,
    error_code text,
    correlation_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    version integer NOT NULL DEFAULT 1 CHECK (version > 0),
    FOREIGN KEY (observation_id, observation_at) REFERENCES monitoring.observations(id, observed_at),
    CHECK (completed_at IS NULL OR started_at IS NULL OR completed_at >= started_at)
);

CREATE TABLE ai_platform.predictions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    observation_id uuid NOT NULL,
    observation_at timestamptz NOT NULL,
    analysis_job_id uuid REFERENCES ai_platform.analysis_jobs(id),
    model_version_id uuid NOT NULL REFERENCES ai_platform.model_versions(id),
    label ai_platform.prediction_label NOT NULL,
    confidence numeric(5,4) NOT NULL CHECK (confidence >= 0 AND confidence <= 1),
    confidence_band ai_platform.confidence_band NOT NULL,
    abstention_reason text,
    quality_warnings jsonb NOT NULL DEFAULT '[]'::jsonb,
    evidence_codes jsonb NOT NULL DEFAULT '[]'::jsonb,
    feature_schema_version text NOT NULL CHECK (char_length(feature_schema_version) <= 80),
    inference_location text NOT NULL CHECK (inference_location IN ('on_device', 'cloud')),
    inference_latency_ms integer CHECK (inference_latency_ms >= 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (observation_id, observation_at) REFERENCES monitoring.observations(id, observed_at),
    CHECK ((label = 'uncertain') = (abstention_reason IS NOT NULL))
);

CREATE TABLE alerting.alerts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id uuid NOT NULL REFERENCES identity.families(id),
    baby_id uuid NOT NULL REFERENCES identity.babies(id),
    prediction_id uuid REFERENCES ai_platform.predictions(id),
    severity alerting.alert_severity NOT NULL,
    status alerting.alert_status NOT NULL DEFAULT 'open',
    title_code text NOT NULL CHECK (char_length(title_code) <= 80),
    guidance_code text NOT NULL CHECK (char_length(guidance_code) <= 80),
    risk_score numeric(5,4) CHECK (risk_score >= 0 AND risk_score <= 1),
    raised_at timestamptz NOT NULL DEFAULT now(),
    resolved_at timestamptz,
    expires_at timestamptz,
    correlation_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    version integer NOT NULL DEFAULT 1 CHECK (version > 0),
    CHECK (resolved_at IS NULL OR resolved_at >= raised_at)
);

CREATE TABLE alerting.alert_acknowledgements (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    alert_id uuid NOT NULL REFERENCES alerting.alerts(id),
    acknowledged_by_user_id uuid NOT NULL REFERENCES identity.users(id),
    acknowledged_at timestamptz NOT NULL DEFAULT now(),
    note text,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE alerting.notifications (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    occurred_at timestamptz NOT NULL DEFAULT now(),
    alert_id uuid NOT NULL REFERENCES alerting.alerts(id),
    user_id uuid NOT NULL REFERENCES identity.users(id),
    channel alerting.notification_channel NOT NULL,
    status alerting.notification_status NOT NULL DEFAULT 'queued',
    provider_message_id text,
    attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    last_attempt_at timestamptz,
    delivered_at timestamptz,
    failure_code text,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (id, occurred_at)
) PARTITION BY RANGE (occurred_at);

CREATE TABLE alerting.notifications_default
    PARTITION OF alerting.notifications DEFAULT;

CREATE TABLE ai_platform.feedback (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id uuid NOT NULL REFERENCES identity.families(id),
    baby_id uuid NOT NULL REFERENCES identity.babies(id),
    prediction_id uuid REFERENCES ai_platform.predictions(id),
    submitted_by_user_id uuid NOT NULL REFERENCES identity.users(id),
    feedback_type text NOT NULL CHECK (feedback_type IN ('helpful', 'not_helpful', 'safety_concern', 'other')),
    feedback_value text CHECK (char_length(feedback_value) <= 80),
    comment_encrypted bytea,
    consent_id uuid REFERENCES identity.consents(id),
    submitted_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE ai_platform.datasets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    dataset_name text NOT NULL CHECK (char_length(dataset_name) <= 120),
    version text NOT NULL CHECK (char_length(version) <= 80),
    manifest_uri text NOT NULL,
    manifest_checksum char(64) NOT NULL CHECK (manifest_checksum ~ '^[a-f0-9]{64}$'),
    dvc_revision text NOT NULL,
    label_set_version text NOT NULL CHECK (char_length(label_set_version) <= 80),
    feature_schema_version text NOT NULL CHECK (char_length(feature_schema_version) <= 80),
    consent_reviewed_at timestamptz NOT NULL,
    retention_until timestamptz,
    status text NOT NULL CHECK (status IN ('draft', 'validated', 'retired')),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (dataset_name, version)
);

CREATE TABLE ai_platform.training_runs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    dataset_id uuid NOT NULL REFERENCES ai_platform.datasets(id),
    output_model_version_id uuid REFERENCES ai_platform.model_versions(id),
    external_run_id text NOT NULL UNIQUE,
    orchestrator text NOT NULL CHECK (char_length(orchestrator) <= 80),
    status ai_platform.training_status NOT NULL DEFAULT 'queued',
    source_git_sha char(40) NOT NULL CHECK (source_git_sha ~ '^[a-f0-9]{40}$'),
    container_image_digest text NOT NULL,
    config_checksum char(64) NOT NULL CHECK (config_checksum ~ '^[a-f0-9]{64}$'),
    random_seed bigint NOT NULL,
    metrics jsonb NOT NULL DEFAULT '{}'::jsonb,
    artifact_uri text,
    started_at timestamptz,
    completed_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (completed_at IS NULL OR started_at IS NULL OR completed_at >= started_at)
);

CREATE TABLE ai_platform.telemetry (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    occurred_at timestamptz NOT NULL DEFAULT now(),
    model_version_id uuid REFERENCES ai_platform.model_versions(id),
    metric_name text NOT NULL CHECK (metric_name ~ '^[a-z][a-z0-9_.]{1,119}$'),
    metric_value numeric NOT NULL,
    dimensions jsonb NOT NULL DEFAULT '{}'::jsonb,
    aggregation_window_start timestamptz NOT NULL,
    aggregation_window_end timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (id, occurred_at),
    CHECK (aggregation_window_end > aggregation_window_start)
) PARTITION BY RANGE (occurred_at);

CREATE TABLE ai_platform.telemetry_default
    PARTITION OF ai_platform.telemetry DEFAULT;

CREATE TABLE platform.idempotency_records (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    scope_key text NOT NULL,
    idempotency_key text NOT NULL,
    request_fingerprint char(64) NOT NULL CHECK (request_fingerprint ~ '^[a-f0-9]{64}$'),
    response_status smallint,
    response_body jsonb,
    locked_until timestamptz,
    expires_at timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CHECK (expires_at > created_at)
);

CREATE TABLE platform.outbox_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    aggregate_type text NOT NULL CHECK (char_length(aggregate_type) <= 120),
    aggregate_id uuid NOT NULL,
    event_type text NOT NULL CHECK (char_length(event_type) <= 180),
    schema_version integer NOT NULL DEFAULT 1 CHECK (schema_version > 0),
    payload jsonb NOT NULL,
    data_classification text NOT NULL DEFAULT 'internal',
    correlation_id uuid,
    causation_id uuid,
    occurred_at timestamptz NOT NULL DEFAULT now(),
    published_at timestamptz,
    publish_attempts integer NOT NULL DEFAULT 0 CHECK (publish_attempts >= 0),
    locked_until timestamptz,
    last_error text,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE platform.inbox_events (
    consumer_name text NOT NULL CHECK (char_length(consumer_name) <= 120),
    event_id uuid NOT NULL,
    received_at timestamptz NOT NULL DEFAULT now(),
    processed_at timestamptz,
    failure_count integer NOT NULL DEFAULT 0 CHECK (failure_count >= 0),
    last_error text,
    PRIMARY KEY (consumer_name, event_id)
);

CREATE TABLE platform.data_deletion_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    requested_by_user_id uuid NOT NULL REFERENCES identity.users(id),
    family_id uuid REFERENCES identity.families(id),
    baby_id uuid REFERENCES identity.babies(id),
    status platform.deletion_request_status NOT NULL DEFAULT 'requested',
    requested_at timestamptz NOT NULL DEFAULT now(),
    due_at timestamptz,
    completed_at timestamptz,
    rejection_reason text,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CHECK (family_id IS NOT NULL OR baby_id IS NOT NULL)
);

CREATE TABLE platform.audit_log (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    occurred_at timestamptz NOT NULL DEFAULT now(),
    schema_name text NOT NULL,
    table_name text NOT NULL,
    record_id uuid,
    operation text NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
    actor_user_id uuid,
    correlation_id uuid,
    old_data jsonb,
    new_data jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (id, occurred_at)
) PARTITION BY RANGE (occurred_at);

CREATE TABLE platform.audit_log_default
    PARTITION OF platform.audit_log DEFAULT;

COMMIT;
