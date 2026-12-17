-- ПР9. Роли проверяются реально выполняемыми SQL-командами.
\pset pager off
\pset footer off
SET TIME ZONE 'UTC';
BEGIN;
SET LOCAL ROLE srez_reader;
SELECT current_user AS test_role, count(*) AS visible_offers FROM srez.catalog_vacancy;
SELECT * FROM srez.market_summary('ru');

DO $$
DECLARE
    reserved_id bigint;
BEGIN
    IF current_user <> 'srez_reader' OR (SELECT count(*) FROM srez.catalog_vacancy) <> 12
        OR (SELECT active FROM srez.market_summary('ru')) IS DISTINCT FROM 7::bigint THEN
        RAISE EXCEPTION 'A01: каталог или функция недоступны либо вернули неожиданные данные';
    END IF;
    RAISE NOTICE 'A01 OK: читатель видит 12 вакансий и сводку по сегменту';

    BEGIN
        PERFORM id FROM srez.import_run;
        RAISE EXCEPTION 'A02: доступны служебные запуски';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'A02 OK: чтение журнала импорта запрещено (42501)';
    END;
    BEGIN
        CALL srez.reserve_import(1, 1, '{}'::jsonb, reserved_id);
        RAISE EXCEPTION 'A03: процедура доступна читателю';
    EXCEPTION WHEN insufficient_privilege THEN
        IF has_function_privilege(
            current_user, 'srez.reserve_import(bigint,bigint,jsonb,bigint)', 'EXECUTE'
        ) THEN
            RAISE EXCEPTION 'A03: ошибка внутри процедуры вместо запрета EXECUTE';
        END IF;
        RAISE NOTICE 'A03 OK: EXECUTE процедуры резервирования запрещён (42501)';
    END;
    BEGIN
        UPDATE srez.vacancy SET source_status = 'closed' WHERE id = 1;
        RAISE EXCEPTION 'A04: читателю разрешено прямое обновление';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'A04 OK: прямой UPDATE карточки запрещён (42501)';
    END;
END;
$$;

SET LOCAL ROLE srez_operator;
SELECT current_user AS test_role, count(*) AS visible_runs FROM srez.import_run;

DO $$
DECLARE
    ru bigint := (SELECT id FROM srez.source WHERE code = 'trudvsem');
    intl_run bigint := (SELECT id FROM srez.import_run WHERE parameters->>'fixture' = 'intl-status');
    visible_id bigint;
    reserved_id bigint;
BEGIN
    IF current_user <> 'srez_operator'
        OR (SELECT count(*) FROM srez.import_run) <> 7
        OR (SELECT count(*) FROM srez.import_issue) <> 6
        OR (SELECT count(*) FROM srez.vacancy_change) <> 7
        OR (SELECT active FROM srez.market_summary('intl')) IS DISTINCT FROM 5::bigint THEN
        RAISE EXCEPTION 'A05: служебные данные и сводка расходятся с тестовым набором';
    END IF;
    RAISE NOTICE 'A05 OK: оператор читает 7 запусков, 6 событий журнала, 7 записей истории';

    -- Первая учебная учётная запись (demo_ru_admin) создаётся в 02_insert_data.sql.
    CALL srez.reserve_import(ru, 1, '{"fixture":"pr9-test"}'::jsonb, reserved_id);
    IF NOT EXISTS (SELECT 1 FROM srez.import_run WHERE id = reserved_id AND status = 'queued') THEN
        RAISE EXCEPTION 'A06: процедура не создала запись';
    END IF;
    RAISE NOTICE 'A06 OK: оператор зарезервировал импорт через CALL, статус queued';

    SELECT id INTO STRICT visible_id FROM srez.catalog_vacancy
    WHERE source_code = 'jobicy' AND title = 'Django Developer';
    CALL srez.apply_confirmed_status(intl_run, visible_id, 'closed', '2026-11-29 10:00+00');
    IF EXISTS (SELECT 1 FROM srez.catalog_vacancy WHERE id = visible_id)
        OR (SELECT active FROM srez.market_summary('intl')) IS DISTINCT FROM 4::bigint
        OR NOT EXISTS (
            SELECT 1 FROM srez.vacancy_change
            WHERE vacancy_id = visible_id AND run_id = intl_run
                AND field_name = 'source_status' AND new_value = '"closed"'::jsonb
        ) THEN
        RAISE EXCEPTION 'A07: обработка статуса не дошла до выдачи или истории';
    END IF;
    RAISE NOTICE 'A07 OK: CALL убрал закрытую карточку из каталога и записал историю';

    BEGIN
        DELETE FROM srez.import_run WHERE id = reserved_id;
        RAISE EXCEPTION 'A08: оператору разрешено удаление запуска';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'A08 OK: прямой DELETE запуска запрещён (42501)';
    END;
    BEGIN
        PERFORM id FROM srez.user_account;
        RAISE EXCEPTION 'A09: оператору открыта таблица учётных записей';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'A09 OK: чтение таблицы учётных записей запрещено (42501)';
    END;
    BEGIN
        UPDATE srez.vacancy SET source_status = 'active' WHERE id = visible_id;
        RAISE EXCEPTION 'A10: оператору разрешён прямой UPDATE';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'A10 OK: оператор не может обойти процедуру прямым UPDATE (42501)';
    END;
    IF has_schema_privilege('srez_reader', 'srez', 'CREATE')
        OR has_schema_privilege('srez_operator', 'srez', 'CREATE')
        OR pg_has_role('srez_reader', 'srez_operator', 'MEMBER')
        OR pg_has_role('srez_reader', 'srez_service', 'MEMBER')
        OR pg_has_role('srez_operator', 'srez_service', 'MEMBER') THEN
        RAISE EXCEPTION 'A11: обнаружены избыточные права';
    END IF;
    RAISE NOTICE 'A11 OK: CREATE в схеме и членство в привилегированных ролях отсутствуют';
END;
$$;

RESET ROLE;
-- Без выдачи прав вспомогательная роль получает только обычный доступ PUBLIC.
CREATE ROLE srez_access_probe NOLOGIN;
SET LOCAL ROLE srez_access_probe;
DO $$
BEGIN
    BEGIN
        PERFORM id FROM srez.catalog_vacancy;
        RAISE EXCEPTION 'A12: объекты доступны через PUBLIC';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'A12 OK: у роли без назначений нет доступа через PUBLIC (42501)';
    END;
END;
$$;
RESET ROLE;
ROLLBACK;

DO $$
BEGIN
    IF (SELECT count(*) FROM srez.catalog_vacancy) <> 12
       OR (SELECT count(*) FROM srez.import_run) <> 7
       OR (SELECT count(*) FROM srez.vacancy_change) <> 7
       OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'srez_access_probe') THEN
        RAISE EXCEPTION 'A13: изоляция тестовых изменений нарушена';
    END IF;
    RAISE NOTICE 'A13 OK: данные и роли возвращены к исходному состоянию';
END;
$$;
