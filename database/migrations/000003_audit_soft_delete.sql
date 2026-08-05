-- Auditing, optimistic-update timestamps and soft-delete helpers.

BEGIN;

CREATE OR REPLACE FUNCTION platform.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION platform.write_audit_log()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, platform
AS $$
DECLARE
    before_row jsonb;
    after_row jsonb;
    record_uuid uuid;
    actor_uuid uuid;
    correlation_uuid uuid;
BEGIN
    IF TG_OP = 'DELETE' THEN
        before_row := to_jsonb(OLD) - ARRAY[
            'notes_encrypted', 'comment_encrypted', 'response_body', 'payload'
        ];
        record_uuid := OLD.id;
    ELSE
        after_row := to_jsonb(NEW) - ARRAY[
            'notes_encrypted', 'comment_encrypted', 'response_body', 'payload'
        ];
        record_uuid := NEW.id;
        IF TG_OP = 'UPDATE' THEN
            before_row := to_jsonb(OLD) - ARRAY[
                'notes_encrypted', 'comment_encrypted', 'response_body', 'payload'
            ];
        END IF;
    END IF;

    actor_uuid := NULLIF(current_setting('app.actor_user_id', true), '')::uuid;
    correlation_uuid := NULLIF(current_setting('app.correlation_id', true), '')::uuid;

    INSERT INTO platform.audit_log (
        occurred_at, schema_name, table_name, record_id, operation,
        actor_user_id, correlation_id, old_data, new_data
    )
    VALUES (
        now(), TG_TABLE_SCHEMA, TG_TABLE_NAME, record_uuid, TG_OP,
        actor_uuid, correlation_uuid, before_row, after_row
    );

    RETURN COALESCE(NEW, OLD);
END;
$$;

CREATE OR REPLACE FUNCTION platform.prevent_audit_log_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'platform.audit_log is append-only';
END;
$$;

CREATE OR REPLACE FUNCTION platform.soft_delete(p_table regclass, p_id uuid)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    EXECUTE format(
        'UPDATE %s SET deleted_at = now(), version = version + 1 WHERE id = $1 AND deleted_at IS NULL',
        p_table
    ) USING p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No active record found in % for id %', p_table, p_id;
    END IF;
END;
$$;

DO $$
DECLARE
    table_name text;
BEGIN
    FOREACH table_name IN ARRAY ARRAY[
        'identity.users', 'identity.families', 'identity.babies',
        'identity.consents', 'identity.subscriptions',
        'device_management.devices', 'device_management.device_capabilities',
        'monitoring.monitoring_sessions', 'ai_platform.model_versions',
        'ai_platform.analysis_jobs', 'alerting.alerts',
        'alerting.notifications', 'platform.idempotency_records',
        'platform.data_deletion_requests'
    ]
    LOOP
        EXECUTE format(
            'CREATE TRIGGER set_updated_at BEFORE UPDATE ON %s
             FOR EACH ROW EXECUTE FUNCTION platform.set_updated_at()',
            table_name
        );
    END LOOP;

    FOREACH table_name IN ARRAY ARRAY[
        'identity.users', 'identity.families', 'identity.family_members',
        'identity.babies', 'identity.consents', 'identity.subscriptions',
        'device_management.devices', 'device_management.device_capabilities',
        'device_management.device_assignments', 'monitoring.monitoring_sessions',
        'monitoring.observations', 'monitoring.audio_records',
        'ai_platform.model_versions', 'ai_platform.analysis_jobs',
        'ai_platform.predictions', 'ai_platform.feedback',
        'ai_platform.datasets', 'ai_platform.training_runs',
        'alerting.alerts', 'alerting.alert_acknowledgements',
        'alerting.notifications', 'platform.idempotency_records',
        'platform.outbox_events', 'platform.inbox_events',
        'platform.data_deletion_requests'
    ]
    LOOP
        EXECUTE format(
            'CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE OR DELETE ON %s
             FOR EACH ROW EXECUTE FUNCTION platform.write_audit_log()',
            table_name
        );
    END LOOP;
END;
$$;

CREATE TRIGGER audit_log_append_only
    BEFORE UPDATE OR DELETE ON platform.audit_log
    FOR EACH ROW EXECUTE FUNCTION platform.prevent_audit_log_mutation();

COMMIT;
