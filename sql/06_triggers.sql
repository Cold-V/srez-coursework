-- ПСУД, ПР8.
BEGIN;

CREATE FUNCTION srez.check_run_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    IF (OLD.status = 'queued' AND NEW.status IN ('running', 'failed'))
        OR (OLD.status = 'running' AND NEW.status IN ('success', 'partial', 'failed')) THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION 'Недопустимый переход статуса импорта: % → %', OLD.status, NEW.status
        USING ERRCODE = '23514';
END;
$$;

CREATE TRIGGER check_run_transition
BEFORE UPDATE OF status ON srez.import_run
FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
EXECUTE FUNCTION srez.check_run_transition();

CREATE FUNCTION srez.audit_vacancy_status() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    run_id bigint := nullif(current_setting('srez.run_id', true), '')::bigint;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM srez.import_run r
        WHERE r.id = run_id AND r.source_id = NEW.source_id AND r.status = 'running'
        FOR UPDATE
    ) THEN
        RAISE EXCEPTION 'Изменение статуса требует выполняющегося запуска того же источника'
            USING ERRCODE = '55000';
    END IF;

    INSERT INTO srez.vacancy_change
        (vacancy_id, run_id, source_id, field_name, old_value, new_value, detected_at)
    VALUES
        (NEW.id, run_id, NEW.source_id, 'source_status', to_jsonb(OLD.source_status),
         to_jsonb(NEW.source_status), NEW.source_status_checked_at);
    RETURN NULL;
END;
$$;

CREATE TRIGGER audit_vacancy_status
AFTER UPDATE OF source_status ON srez.vacancy
FOR EACH ROW WHEN (OLD.source_status IS DISTINCT FROM NEW.source_status)
EXECUTE FUNCTION srez.audit_vacancy_status();

REVOKE EXECUTE ON FUNCTION srez.check_run_transition() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION srez.audit_vacancy_status() FROM PUBLIC;
COMMIT;
