-- ПСУД, ПР8.
BEGIN;

CREATE PROCEDURE srez.reserve_import(
    IN p_source_id bigint, IN p_initiator_id bigint, IN p_parameters jsonb,
    INOUT p_run_id bigint DEFAULT NULL
)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    IF p_source_id IS NULL OR jsonb_typeof(p_parameters) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Требуются источник и параметры в виде объекта JSON'
            USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM srez.user_account
        WHERE id = p_initiator_id AND admin_enabled
    ) THEN
        RAISE EXCEPTION 'Учётной записи не разрешён запуск импорта'
            USING ERRCODE = '42501';
    END IF;

    INSERT INTO srez.import_run (source_id, initiator_id, parameters)
    VALUES (p_source_id, p_initiator_id, p_parameters)
    RETURNING id INTO p_run_id;
END;
$$;

CREATE PROCEDURE srez.apply_confirmed_status(
    p_run_id bigint, p_vacancy_id bigint, p_status text, p_checked_at timestamptz
)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    run_source bigint;
    vacancy_source bigint;
    last_status text;
    last_checked_at timestamptz;
    previous_run_context text;
BEGIN
    IF p_status IS NULL OR p_status NOT IN ('active', 'closed', 'unknown')
       OR p_checked_at IS NULL OR NOT isfinite(p_checked_at) THEN
        RAISE EXCEPTION 'Требуются допустимый статус и время сверки'
            USING ERRCODE = '22023';
    END IF;

    SELECT source_id INTO run_source
    FROM srez.import_run WHERE id = p_run_id AND status = 'running'
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Для сверки необходим выполняющийся запуск'
            USING ERRCODE = '55000';
    END IF;

    SELECT source_id, source_status, source_status_checked_at
    INTO vacancy_source, last_status, last_checked_at
    FROM srez.vacancy WHERE id = p_vacancy_id
    FOR UPDATE;
    IF NOT FOUND OR vacancy_source <> run_source THEN
        RAISE EXCEPTION 'Карточка не относится к источнику запуска'
            USING ERRCODE = '22023';
    END IF;
    IF p_checked_at < last_checked_at OR
       (p_checked_at = last_checked_at AND p_status IS DISTINCT FROM last_status) THEN
        RAISE EXCEPTION 'Результат сверки устарел или противоречит сохранённому'
            USING ERRCODE = '22023';
    END IF;
    IF p_checked_at = last_checked_at AND p_status IS NOT DISTINCT FROM last_status THEN
        RETURN;
    END IF;

    -- Триггер получает конкретный запуск, который уже проверен и заблокирован.
    previous_run_context := current_setting('srez.run_id', true);
    PERFORM set_config('srez.run_id', p_run_id::text, true);
    UPDATE srez.vacancy
    SET source_status = p_status, source_status_checked_at = p_checked_at
    WHERE id = p_vacancy_id;
    PERFORM set_config('srez.run_id', coalesce(previous_run_context, ''), true);
END;
$$;

REVOKE EXECUTE ON PROCEDURE srez.reserve_import(bigint, bigint, jsonb, bigint) FROM PUBLIC;
REVOKE EXECUTE ON PROCEDURE srez.apply_confirmed_status(bigint, bigint, text, timestamptz) FROM PUBLIC;
COMMIT;
