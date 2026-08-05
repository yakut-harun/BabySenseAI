-- Run after all migrations against PostgreSQL 16+.
DO $$
DECLARE
    missing_tables text[];
    partition_count integer;
    trigger_count integer;
BEGIN
    SELECT array_agg(expected.table_name ORDER BY expected.table_name)
    INTO missing_tables
    FROM (
        VALUES
            ('identity.users'), ('identity.families'), ('identity.babies'),
            ('device_management.devices'), ('monitoring.monitoring_sessions'),
            ('monitoring.observations'), ('monitoring.audio_records'),
            ('ai_platform.predictions'), ('ai_platform.model_versions'),
            ('ai_platform.datasets'), ('ai_platform.training_runs'),
            ('ai_platform.telemetry'), ('alerting.alerts'),
            ('alerting.notifications'), ('platform.audit_log'),
            ('platform.outbox_events'), ('platform.inbox_events')
    ) AS expected(table_name)
    WHERE to_regclass(expected.table_name) IS NULL;

    IF missing_tables IS NOT NULL THEN
        RAISE EXCEPTION 'Missing tables: %', array_to_string(missing_tables, ', ');
    END IF;

    SELECT count(*)
    INTO partition_count
    FROM pg_inherits
    WHERE inhparent IN (
        'monitoring.monitoring_sessions'::regclass,
        'monitoring.observations'::regclass,
        'alerting.notifications'::regclass,
        'ai_platform.telemetry'::regclass,
        'platform.audit_log'::regclass
    );

    IF partition_count < 10 THEN
        RAISE EXCEPTION 'Expected at least ten monthly/default partitions, found %', partition_count;
    END IF;

    SELECT count(*)
    INTO trigger_count
    FROM pg_trigger
    WHERE tgrelid = 'platform.audit_log'::regclass
      AND tgname = 'audit_log_append_only'
      AND NOT tgisinternal;

    IF trigger_count <> 1 THEN
        RAISE EXCEPTION 'Append-only audit trigger is missing';
    END IF;
END;
$$;

SELECT
    n.nspname AS schema_name,
    c.relname AS table_name,
    c.relispartition AS is_partition,
    pg_size_pretty(pg_total_relation_size(c.oid)) AS total_size
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname IN (
    'identity', 'device_management', 'monitoring',
    'alerting', 'ai_platform', 'platform'
)
  AND c.relkind IN ('r', 'p')
ORDER BY schema_name, table_name;
