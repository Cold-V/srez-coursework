-- Проверки выполняются для новых событий. Исходная выборка содержит уже завершённые запуски.
BEGIN;

CREATE FUNCTION srez.check_issue_context() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    parent_status text;
    parent_start timestamptz;
BEGIN
    SELECT status, started_at INTO parent_status, parent_start
    FROM srez.import_run WHERE id = NEW.run_id FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Запуск для события отсутствует' USING ERRCODE = '23503';
    END IF;
    IF NEW.occurred_at < parent_start
        OR parent_status NOT IN ('queued', 'running')
        OR (parent_status = 'queued' AND (NEW.stage <> 'fetch' OR NEW.severity <> 'warning')) THEN
        RAISE EXCEPTION 'Стадия, уровень или время события не соответствуют запуску'
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER check_issue_context
BEFORE INSERT OR UPDATE ON srez.import_issue
FOR EACH ROW EXECUTE FUNCTION srez.check_issue_context();

CREATE FUNCTION srez.check_change_context() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    IF TG_OP <> 'INSERT' THEN
        RAISE EXCEPTION 'Зарегистрированное изменение сохраняется в истории'
            USING ERRCODE = '55000';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM srez.import_run r
        JOIN srez.vacancy v ON v.source_id = r.source_id
        WHERE r.id = NEW.run_id AND v.id = NEW.vacancy_id AND r.source_id = NEW.source_id
          AND r.status = 'running'
          AND (NEW.field_name <> 'source_status'
               OR to_jsonb(v.source_status) IS NOT DISTINCT FROM NEW.new_value)
        FOR SHARE OF r
    ) THEN
        RAISE EXCEPTION 'История не соответствует карточке или активному запуску источника'
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER check_change_context
BEFORE INSERT OR UPDATE OR DELETE ON srez.vacancy_change
FOR EACH ROW EXECUTE FUNCTION srez.check_change_context();

-- Оператор меняет одно служебное поле. Ожидаемое значение защищает от потери параллельной правки.
CREATE PROCEDURE srez.set_run_note(p_run_id bigint, p_expected text, p_note text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    IF p_note IS NOT NULL AND (btrim(p_note) = '' OR length(p_note) > 400) THEN
        RAISE EXCEPTION 'Для примечания требуется от 1 до 400 символов' USING ERRCODE = '22023';
    END IF;
    UPDATE srez.import_run
    SET parameters = CASE WHEN p_note IS NULL THEN parameters - 'operator_note'
                          ELSE jsonb_set(parameters, '{operator_note}', to_jsonb(btrim(p_note))) END
    WHERE id = p_run_id AND (parameters->>'operator_note') IS NOT DISTINCT FROM p_expected;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Примечание уже изменено или запуск отсутствует' USING ERRCODE = '55000';
    END IF;
END;
$$;

GRANT SELECT (started_at) ON srez.import_run TO srez_service;
REVOKE EXECUTE ON FUNCTION srez.check_issue_context(), srez.check_change_context() FROM PUBLIC;
REVOKE EXECUTE ON PROCEDURE srez.set_run_note(bigint, text, text) FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE srez.set_run_note(bigint, text, text) TO srez_operator;
ALTER PROCEDURE srez.set_run_note(bigint, text, text) OWNER TO srez_service;
COMMIT;
