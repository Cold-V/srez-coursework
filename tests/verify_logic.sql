-- ПР8. Любое несовпадение останавливает psql, тестовые изменения откатываются.
\pset pager off
\pset footer off
SET TIME ZONE 'UTC';
BEGIN;

\echo Сводка по российскому сегменту
SELECT * FROM srez.market_summary('ru');

DO $$
DECLARE
    ru bigint := (SELECT id FROM srez.source WHERE code = 'trudvsem');
    admin_id bigint := (SELECT id FROM srez.user_account WHERE username = 'demo_ru_admin');
    disabled_id bigint := (SELECT id FROM srez.user_account WHERE username = 'demo_disabled');
    running_id bigint := (SELECT id FROM srez.import_run WHERE parameters->>'fixture' = 'intl-status');
    test_vacancy_id bigint := (SELECT id FROM srez.vacancy WHERE external_id = '00054');
    other_id bigint := (SELECT id FROM srez.vacancy WHERE external_id = '00043');
    before_history bigint := (SELECT count(*) FROM srez.vacancy_change);
    before_fetched timestamptz;
    reserved_id bigint;
BEGIN
    IF (SELECT count(*) FROM srez.market_summary('ru')) <> 1
        OR NOT EXISTS (
            SELECT 1 FROM srez.market_summary('ru')
            WHERE source_code = 'trudvsem' AND stored = 10 AND active = 7
        )
        OR EXISTS (SELECT 1 FROM srez.market_summary('absent'))
        OR EXISTS (SELECT 1 FROM srez.market_summary(NULL)) THEN
        RAISE EXCEPTION 'S01: неожиданный результат функции';
    END IF;
    RAISE NOTICE 'S01 OK: функция ru = 10 / 7, неизвестный сегмент и NULL пусты';

    BEGIN
        CALL srez.reserve_import(ru, disabled_id, '{}'::jsonb, reserved_id);
        RAISE EXCEPTION 'S02: запуск разрешён заблокированной записи';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'S02 OK: запуск недоступен отключённой учётной записи (42501)';
    END;
    BEGIN
        CALL srez.reserve_import(ru, admin_id, '[]'::jsonb, reserved_id);
        RAISE EXCEPTION 'S03: приняты параметры-массив';
    EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE 'S03 OK: массив вместо объекта JSON отклонён (22023)';
    END;
    CALL srez.reserve_import(ru, admin_id, '{"fixture":"pr8-test"}'::jsonb, reserved_id);
    IF NOT EXISTS (
        SELECT 1 FROM srez.import_run
        WHERE id = reserved_id AND status = 'queued' AND source_id = ru
    ) THEN
        RAISE EXCEPTION 'S04: запуск не создан';
    END IF;
    RAISE NOTICE 'S04 OK: создан запуск со статусом queued, возвращён ID';

    BEGIN
        CALL srez.reserve_import(ru, admin_id, '{}'::jsonb, reserved_id);
        RAISE EXCEPTION 'S05: создан повторный незавершённый импорт';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'S05 OK: второй незавершённый запуск отклонён (23505)';
    END;
    BEGIN
        UPDATE srez.import_run SET status = 'success', finished_at = started_at
        WHERE id = reserved_id;
        RAISE EXCEPTION 'S06: принят переход queued → success';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'S06 OK: переход queued → success запрещён (23514)';
    END;
    UPDATE srez.import_run SET status = 'running' WHERE id = reserved_id;
    UPDATE srez.import_run SET status = 'success', finished_at = started_at
    WHERE id = reserved_id;
    IF NOT EXISTS (SELECT 1 FROM srez.import_run WHERE id = reserved_id AND status = 'success') THEN
        RAISE EXCEPTION 'S07: корректная цепочка переходов не выполнена';
    END IF;
    BEGIN
        UPDATE srez.import_run SET status = 'running', finished_at = NULL
        WHERE id = reserved_id;
        RAISE EXCEPTION 'S07: закрытый запуск снова переведён в работу';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'S07 OK: queued → running → success принят; обратный переход отклонён (23514)';
    END;

    BEGIN
        UPDATE srez.vacancy SET source_status = 'closed' WHERE id = test_vacancy_id;
        RAISE EXCEPTION 'S08: принято изменение без контекста запуска';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN
        RAISE NOTICE 'S08 OK: прямое изменение без запуска отклонено (55000)';
    END;
    BEGIN
        CALL srez.apply_confirmed_status(running_id, other_id, 'closed', '2026-11-29 10:00+00');
        RAISE EXCEPTION 'S09: принята карточка чужого источника';
    EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE 'S09 OK: карточка другого источника отклонена (22023)';
    END;
    BEGIN
        CALL srez.apply_confirmed_status(running_id, test_vacancy_id, 'closed', '2026-11-08 10:00+00');
        RAISE EXCEPTION 'S10: принято устаревшее время';
    EXCEPTION WHEN invalid_parameter_value THEN
        RAISE NOTICE 'S10 OK: устаревшая сверка отклонена (22023)';
    END;
    IF (SELECT v.source_status FROM srez.vacancy v WHERE v.id = test_vacancy_id) IS DISTINCT FROM 'active'
        OR (SELECT count(*) FROM srez.vacancy_change) <> before_history THEN
        RAISE EXCEPTION 'S08–S10: отказ сохранил частичное изменение';
    END IF;

    SELECT last_fetched_at INTO before_fetched FROM srez.vacancy WHERE id = test_vacancy_id;
    CALL srez.apply_confirmed_status(running_id, test_vacancy_id, 'closed', '2026-11-29 10:15+00');
    IF NOT EXISTS (
        SELECT 1 FROM srez.vacancy v
        WHERE v.id = test_vacancy_id AND v.source_status = 'closed'
            AND v.source_status_checked_at = timestamptz '2026-11-29 10:15+00'
            AND v.last_fetched_at = before_fetched
    ) OR NOT EXISTS (
        SELECT 1 FROM srez.vacancy_change a
        WHERE a.vacancy_id = test_vacancy_id AND a.run_id = running_id
            AND a.field_name = 'source_status' AND a.old_value = '"active"'::jsonb
            AND a.new_value = '"closed"'::jsonb
            AND a.detected_at = timestamptz '2026-11-29 10:15+00'
    ) THEN
        RAISE EXCEPTION 'S11: статус или запись истории неверны';
    END IF;
    RAISE NOTICE 'S11 OK: active → closed и одна запись в истории; дата загрузки та же';

    CALL srez.apply_confirmed_status(running_id, test_vacancy_id, 'closed', '2026-11-29 10:15+00');
    CALL srez.apply_confirmed_status(running_id, test_vacancy_id, 'closed', '2026-11-29 10:30+00');
    IF (SELECT count(*) FROM srez.vacancy_change) <> before_history + 1
        OR (SELECT source_status_checked_at FROM srez.vacancy WHERE id = test_vacancy_id)
            IS DISTINCT FROM timestamptz '2026-11-29 10:30+00' THEN
        RAISE EXCEPTION 'S12: повторная сверка дала лишнюю запись или не обновила время';
    END IF;
    RAISE NOTICE 'S12 OK: повторы без смены статуса не дублируют историю';
END;
$$;

SELECT v.external_id, v.source_status, v.source_status_checked_at AS checked_at
FROM srez.vacancy v WHERE v.external_id = '00054';
SELECT field_name, old_value, new_value, detected_at
FROM srez.vacancy_change WHERE detected_at = '2026-11-29 10:15+00';
ROLLBACK;

SELECT (SELECT source_status FROM srez.vacancy WHERE external_id = '00054') AS restored_status,
       (SELECT count(*) FROM srez.vacancy_change) AS restored_history,
       (SELECT count(*) FROM srez.import_run) AS restored_runs;

DO $$
BEGIN
    IF (SELECT source_status FROM srez.vacancy WHERE external_id = '00054') IS DISTINCT FROM 'active'
        OR (SELECT count(*) FROM srez.vacancy_change) <> 7
        OR (SELECT count(*) FROM srez.import_run) <> 7 THEN
        RAISE EXCEPTION 'S13: после отката сохранились тестовые записи';
    END IF;
    RAISE NOTICE 'S13 OK: ROLLBACK восстановил карточку, историю и запуски';
END;
$$;
