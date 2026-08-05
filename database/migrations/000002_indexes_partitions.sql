-- Query indexes and monthly partitions. Run after 000001_initial_schema.sql.

BEGIN;

CREATE UNIQUE INDEX users_active_email_uk
    ON identity.users (email) WHERE deleted_at IS NULL;
CREATE INDEX family_members_active_user_idx
    ON identity.family_members (user_id, family_id) WHERE revoked_at IS NULL;
CREATE INDEX babies_active_family_idx
    ON identity.babies (family_id, display_name) WHERE deleted_at IS NULL;
CREATE INDEX consents_active_scope_idx
    ON identity.consents (family_id, baby_id, consent_type, expires_at)
    WHERE status = 'granted';
CREATE UNIQUE INDEX subscriptions_one_active_per_family_uk
    ON identity.subscriptions (family_id)
    WHERE status IN ('trialing', 'active', 'past_due') AND deleted_at IS NULL;

CREATE INDEX devices_active_family_idx
    ON device_management.devices (family_id, status) WHERE deleted_at IS NULL;
CREATE UNIQUE INDEX device_assignments_one_active_device_uk
    ON device_management.device_assignments (device_id) WHERE unassigned_at IS NULL;
CREATE INDEX device_assignments_active_baby_idx
    ON device_management.device_assignments (baby_id, assigned_at DESC) WHERE unassigned_at IS NULL;

CREATE INDEX monitoring_sessions_active_baby_idx
    ON monitoring.monitoring_sessions (baby_id, started_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX observations_baby_time_idx
    ON monitoring.observations (baby_id, observed_at DESC);
CREATE INDEX observations_session_time_idx
    ON monitoring.observations (session_id, observed_at DESC) WHERE session_id IS NOT NULL;
CREATE INDEX observations_payload_gin_idx
    ON monitoring.observations USING gin (payload jsonb_path_ops);
CREATE INDEX audio_records_retention_idx
    ON monitoring.audio_records (retention_until) WHERE deleted_at IS NULL;
CREATE INDEX analysis_jobs_pending_idx
    ON ai_platform.analysis_jobs (created_at)
    WHERE status IN ('queued', 'running');
CREATE INDEX predictions_observation_idx
    ON ai_platform.predictions (observation_id, observation_at DESC);
CREATE INDEX predictions_model_time_idx
    ON ai_platform.predictions (model_version_id, created_at DESC);
CREATE UNIQUE INDEX model_versions_one_production_uk
    ON ai_platform.model_versions (model_name, runtime) WHERE stage = 'production';
CREATE INDEX feedback_prediction_idx
    ON ai_platform.feedback (prediction_id, submitted_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX training_runs_dataset_idx
    ON ai_platform.training_runs (dataset_id, created_at DESC);

CREATE INDEX alerts_open_family_idx
    ON alerting.alerts (family_id, raised_at DESC)
    WHERE status IN ('open', 'acknowledged') AND deleted_at IS NULL;
CREATE INDEX alerts_open_baby_idx
    ON alerting.alerts (baby_id, severity DESC, raised_at DESC)
    WHERE status = 'open' AND deleted_at IS NULL;
CREATE INDEX acknowledgements_alert_idx
    ON alerting.alert_acknowledgements (alert_id, acknowledged_at DESC);
CREATE INDEX notifications_pending_idx
    ON alerting.notifications (occurred_at)
    WHERE status IN ('queued', 'failed');

CREATE UNIQUE INDEX idempotency_scope_key_uk
    ON platform.idempotency_records (scope_key, idempotency_key);
CREATE INDEX idempotency_expiry_idx
    ON platform.idempotency_records (expires_at);
CREATE INDEX outbox_unpublished_idx
    ON platform.outbox_events (occurred_at)
    WHERE published_at IS NULL;
CREATE INDEX inbox_unprocessed_idx
    ON platform.inbox_events (received_at) WHERE processed_at IS NULL;
CREATE INDEX deletion_requests_open_idx
    ON platform.data_deletion_requests (status, requested_at)
    WHERE status IN ('requested', 'in_progress');
CREATE INDEX audit_record_idx
    ON platform.audit_log (schema_name, table_name, record_id, occurred_at DESC);

CREATE OR REPLACE FUNCTION platform.create_monthly_partitions(
    p_month date DEFAULT date_trunc('month', now())::date
)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    month_start date := date_trunc('month', p_month)::date;
    month_end date := (date_trunc('month', p_month) + interval '1 month')::date;
    suffix text := to_char(month_start, 'YYYYMM');
BEGIN
    EXECUTE format(
        'CREATE TABLE IF NOT EXISTS monitoring.monitoring_sessions_%1$s
         PARTITION OF monitoring.monitoring_sessions
         FOR VALUES FROM (%2$L) TO (%3$L)',
        suffix, month_start, month_end
    );
    EXECUTE format(
        'CREATE TABLE IF NOT EXISTS monitoring.observations_%1$s
         PARTITION OF monitoring.observations
         FOR VALUES FROM (%2$L) TO (%3$L)',
        suffix, month_start, month_end
    );
    EXECUTE format(
        'CREATE TABLE IF NOT EXISTS alerting.notifications_%1$s
         PARTITION OF alerting.notifications
         FOR VALUES FROM (%2$L) TO (%3$L)',
        suffix, month_start, month_end
    );
    EXECUTE format(
        'CREATE TABLE IF NOT EXISTS ai_platform.telemetry_%1$s
         PARTITION OF ai_platform.telemetry
         FOR VALUES FROM (%2$L) TO (%3$L)',
        suffix, month_start, month_end
    );
    EXECUTE format(
        'CREATE TABLE IF NOT EXISTS platform.audit_log_%1$s
         PARTITION OF platform.audit_log
         FOR VALUES FROM (%2$L) TO (%3$L)',
        suffix, month_start, month_end
    );
END;
$$;

SELECT platform.create_monthly_partitions(date_trunc('month', now())::date);
SELECT platform.create_monthly_partitions((date_trunc('month', now()) + interval '1 month')::date);

COMMIT;
