-- Проверка ПР6. Запуск: psql -X -v ON_ERROR_STOP=1 -d <учебная_БД> -f verify_schema.sql
\pset pager off
\pset footer off
\set QUIET 1
BEGIN;
SET LOCAL search_path = srez, pg_catalog;
\set QUIET 0

\echo === PostgreSQL и структура схемы srez ===
SELECT current_setting('server_version') AS version, current_database() AS database;

SELECT c.relname AS "Таблица",
       count(*) FILTER (WHERE k.contype = 'p') AS "PK",
       count(*) FILTER (WHERE k.contype = 'f') AS "FK",
       count(*) FILTER (WHERE k.contype = 'u') AS "UNIQUE",
       count(*) FILTER (WHERE k.contype = 'c') AS "CHECK"
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
LEFT JOIN pg_constraint k ON k.conrelid = c.oid
WHERE n.nspname = 'srez' AND c.relkind = 'r'
GROUP BY c.relname
ORDER BY c.relname;

\set QUIET 1
CREATE TEMP TABLE results (
    case_no integer GENERATED ALWAYS AS IDENTITY,
    scenario text NOT NULL,
    result text NOT NULL
);

CREATE FUNCTION pg_temp.expect_rejected(scenario text, statement text, expected_code text, expected_name text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    actual_code text;
    actual_name text;
BEGIN
    BEGIN
        EXECUTE statement;
        RAISE EXCEPTION 'Ожидался отказ: %', scenario;
    EXCEPTION
        WHEN integrity_constraint_violation THEN
            GET STACKED DIAGNOSTICS actual_code = RETURNED_SQLSTATE, actual_name = CONSTRAINT_NAME;
            IF actual_code <> expected_code OR (expected_name IS NOT NULL AND actual_name <> expected_name) THEN
                RAISE EXCEPTION '%: получены % и %, ожидались % и %',
                    scenario, actual_code, actual_name, expected_code, expected_name;
            END IF;
    END;
    INSERT INTO results (scenario, result) VALUES (scenario, 'OK / ' || actual_code);
END;
$$;

DO $$
BEGIN
    IF (SELECT count(*) FROM information_schema.tables WHERE table_schema = 'srez') <> 8 THEN
        RAISE EXCEPTION 'В физической схеме ожидаются восемь таблиц';
    END IF;
    IF (SELECT count(*) FROM pg_constraint k JOIN pg_namespace n ON n.oid=k.connamespace
        WHERE n.nspname='srez' AND k.contype='f') <> 8 THEN
        RAISE EXCEPTION 'В физической схеме ожидаются восемь внешних ключей';
    END IF;
    IF (SELECT count(*) FROM pg_constraint k JOIN pg_namespace n ON n.oid=k.connamespace
        WHERE n.nspname='srez' AND k.contype='p') <> 8 THEN
        RAISE EXCEPTION 'В физической схеме ожидаются восемь первичных ключей';
    END IF;
END;
$$;

INSERT INTO source (id, code, name, base_url, adapter, market_segment) VALUES
    (1, 'sample-ru', 'Учебный источник РФ', 'https://example.invalid/ru', 'test-json', 'ru'),
    (2, 'sample-intl', 'Учебный международный источник', 'https://example.invalid/intl', 'test-json', 'intl');
INSERT INTO user_account (id, username, admin_enabled) VALUES (1, 'demo_admin', true);
INSERT INTO vacancy (id, source_id, external_id, title, first_fetched_at, last_fetched_at, salary_min, salary_max)
VALUES
    (1, 1, '00042', 'Инженер данных', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, 120000, 180000),
    (2, 2, '00042', 'Аналитик данных', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, NULL, NULL),
    (3, 1, '043', 'Разработчик', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, 160000, NULL);
INSERT INTO skill (id, name) VALUES (1, 'postgresql');
INSERT INTO vacancy_skill (vacancy_id, skill_id) VALUES (1, 1), (3, 1);
INSERT INTO import_run (id, source_id, initiator_id, parameters)
VALUES (1, 1, 1, '{}'), (2, 2, 1, '{}');
UPDATE import_run SET status='running' WHERE id=1;
INSERT INTO import_issue (id, run_id, stage, severity, message)
VALUES (1, 1, 'normalize', 'warning', 'Учебное предупреждение');
INSERT INTO vacancy_change (id, vacancy_id, run_id, source_id, field_name, old_value, new_value)
VALUES (1, 1, 1, 1, 'title', '"Разработчик ETL"', '"Инженер данных"');
INSERT INTO results (scenario, result) VALUES
    ('Связанные строки созданы во всех таблицах', 'OK'),
    ('Одинаковый внешний ID в разных источниках', 'OK'),
    ('Пустая зарплата и одна заполненная граница', 'OK');

DO $tests$
BEGIN
    PERFORM pg_temp.expect_rejected('Повтор кода источника',
        $$UPDATE source SET code='sample-ru' WHERE id=2$$, '23505', 'source_code_key');
    PERFORM pg_temp.expect_rejected('Неизвестный сегмент',
        $$UPDATE source SET market_segment='other' WHERE id=1$$, '23514', 'source_market_segment');
    PERFORM pg_temp.expect_rejected('Пустой код профиля',
        $$UPDATE source SET code=' ' WHERE id=1$$, '23514', 'source_required_text');
    PERFORM pg_temp.expect_rejected('Повтор имени учётной записи',
        $$INSERT INTO user_account (id, username) VALUES (9, 'demo_admin')$$, '23505', 'user_account_username_key');
    PERFORM pg_temp.expect_rejected('Пустое имя учётной записи',
        $$UPDATE user_account SET username='' WHERE id=1$$, '23514', 'user_account_username_not_blank');
    PERFORM pg_temp.expect_rejected('Дубль внешнего ID внутри источника',
        $$UPDATE vacancy SET external_id='00042' WHERE id=3$$, '23505', 'vacancy_source_external_key');
    PERFORM pg_temp.expect_rejected('Нет обязательного заголовка',
        $$UPDATE vacancy SET title=NULL WHERE id=1$$, '23502');
    PERFORM pg_temp.expect_rejected('Пустой внешний ID',
        $$UPDATE vacancy SET external_id=' ' WHERE id=1$$, '23514', 'vacancy_required_text');
    PERFORM pg_temp.expect_rejected('Отрицательный опыт',
        $$UPDATE vacancy SET experience_years=-1 WHERE id=1$$, '23514', 'vacancy_experience_nonnegative');
    PERFORM pg_temp.expect_rejected('Нижняя зарплата превышает верхнюю',
        $$UPDATE vacancy SET salary_min=190000 WHERE id=1$$, '23514', 'vacancy_salary_bounds');
    PERFORM pg_temp.expect_rejected('Отрицательная граница зарплаты',
        $$UPDATE vacancy SET salary_min=-1 WHERE id=1$$, '23514', 'vacancy_salary_bounds');
    PERFORM pg_temp.expect_rejected('Некорректный код валюты',
        $$UPDATE vacancy SET salary_currency='руб' WHERE id=1$$, '23514', 'vacancy_salary_currency_code');
    PERFORM pg_temp.expect_rejected('Время повторной загрузки раньше первой',
        $$UPDATE vacancy SET last_fetched_at=first_fetched_at - INTERVAL '1 minute' WHERE id=1$$,
        '23514', 'vacancy_fetch_order');
    PERFORM pg_temp.expect_rejected('Статус вне принятых значений',
        $$UPDATE vacancy SET source_status='missing',source_status_checked_at=now() WHERE id=1$$,
        '23514', 'vacancy_source_status_value');
    PERFORM pg_temp.expect_rejected('Статус без времени проверки',
        $$UPDATE vacancy SET source_status='closed' WHERE id=1$$, '23514', 'vacancy_status_has_check_time');
    PERFORM pg_temp.expect_rejected('Неизвестный источник вакансии',
        $$UPDATE vacancy SET source_id=999 WHERE id=2$$, '23503', 'vacancy_source_id_fkey');
    PERFORM pg_temp.expect_rejected('Повтор названия навыка',
        $$INSERT INTO skill (id, name) VALUES (9, 'postgresql')$$, '23505', 'skill_name_key');
    PERFORM pg_temp.expect_rejected('Ненормализованный навык',
        $$UPDATE skill SET name=' PostgreSQL ' WHERE id=1$$, '23514', 'skill_normalized_name');
    PERFORM pg_temp.expect_rejected('Повтор пары «вакансия и навык»',
        $$INSERT INTO vacancy_skill VALUES (1,1)$$, '23505', 'vacancy_skill_pkey');
    PERFORM pg_temp.expect_rejected('Отсутствует навык для связи',
        $$INSERT INTO vacancy_skill VALUES (1,999)$$, '23503', 'vacancy_skill_skill_id_fkey');
    PERFORM pg_temp.expect_rejected('Отсутствует вакансия для связи',
        $$INSERT INTO vacancy_skill VALUES (999,1)$$, '23503', 'vacancy_skill_vacancy_id_fkey');
    PERFORM pg_temp.expect_rejected('Второй незавершённый импорт',
        $$INSERT INTO import_run (id,source_id,initiator_id,parameters) VALUES (9,1,1,'{}')$$,
        '23505', 'import_run_one_unfinished');
    PERFORM pg_temp.expect_rejected('Параметры запуска заданы массивом',
        $$UPDATE import_run SET parameters='[]' WHERE id=1$$, '23514', 'import_run_parameters_object');
    PERFORM pg_temp.expect_rejected('Неизвестное состояние запуска',
        $$UPDATE import_run SET status='other' WHERE id=1$$, '23514', 'import_run_status_value');
    PERFORM pg_temp.expect_rejected('Завершённому запуску не задано время окончания',
        $$UPDATE import_run SET status='success' WHERE id=1$$, '23514', 'import_run_finish_consistent');
    PERFORM pg_temp.expect_rejected('Сумма обработанных записей превышает полученные',
        $$UPDATE import_run SET new_count=1 WHERE id=1$$, '23514', 'import_run_counts_valid');
    PERFORM pg_temp.expect_rejected('Несуществующий источник запуска',
        $$UPDATE import_run SET source_id=999 WHERE id=2$$, '23503', 'import_run_source_id_fkey');
    PERFORM pg_temp.expect_rejected('Несуществующий инициатор',
        $$UPDATE import_run SET initiator_id=999 WHERE id=1$$, '23503', 'import_run_initiator_id_fkey');
    PERFORM pg_temp.expect_rejected('Неизвестный запуск для ошибки',
        $$UPDATE import_issue SET run_id=999 WHERE id=1$$, '23503', 'import_issue_run_id_fkey');
    PERFORM pg_temp.expect_rejected('Неизвестный этап ошибки',
        $$UPDATE import_issue SET stage='other' WHERE id=1$$, '23514', 'import_issue_stage_value');
    PERFORM pg_temp.expect_rejected('Неизвестный уровень ошибки',
        $$UPDATE import_issue SET severity='other' WHERE id=1$$, '23514', 'import_issue_severity_value');
    PERFORM pg_temp.expect_rejected('Ошибка без причины',
        $$UPDATE import_issue SET message='' WHERE id=1$$, '23514', 'import_issue_message_not_blank');
    PERFORM pg_temp.expect_rejected('История с запуском другого источника',
        $$UPDATE vacancy_change SET run_id=2 WHERE id=1$$, '23503', 'vacancy_change_run_fk');
    PERFORM pg_temp.expect_rejected('История с вакансией другого источника',
        $$UPDATE vacancy_change SET vacancy_id=2 WHERE id=1$$, '23503', 'vacancy_change_vacancy_fk');
    PERFORM pg_temp.expect_rejected('История с пустым именем поля',
        $$UPDATE vacancy_change SET field_name='' WHERE id=1$$, '23514', 'vacancy_change_field_not_blank');
    PERFORM pg_temp.expect_rejected('Прежнее и новое значения в истории равны',
        $$UPDATE vacancy_change SET new_value=old_value WHERE id=1$$, '23514', 'vacancy_change_value_differs');
    PERFORM pg_temp.expect_rejected('Удаление источника с зависимыми строками',
        $$DELETE FROM source WHERE id=1$$, '23503');
END;
$tests$;

UPDATE vacancy SET source_status='closed', source_status_checked_at=CURRENT_TIMESTAMP WHERE id=1;
UPDATE import_run
SET status='success', finished_at=CURRENT_TIMESTAMP, pages=1, received_count=1, new_count=1
WHERE id=1;
INSERT INTO import_run (id, source_id, initiator_id, parameters) VALUES (3, 1, 1, '{}');
DELETE FROM vacancy WHERE id=3;

DO $$
BEGIN
    IF EXISTS (SELECT FROM vacancy_skill WHERE vacancy_id=3) OR
       NOT EXISTS (SELECT FROM skill WHERE id=1) OR
       NOT EXISTS (SELECT FROM vacancy_change WHERE vacancy_id=1) THEN
        RAISE EXCEPTION 'Неверное удаление зависимых данных';
    END IF;
END;
$$;
INSERT INTO results (scenario, result) VALUES
    ('Статус закрытия с временем проверки', 'OK'),
    ('Следующая загрузка после завершённой', 'OK'),
    ('Удалена только зависимая связь с навыком', 'OK');
\set QUIET 0

\echo === Проверки данных и ограничений ===
SELECT case_no AS "№", scenario AS "Сценарий", result AS "Результат"
FROM results ORDER BY case_no;
SELECT count(*) AS "Всего", count(*) FILTER (WHERE result LIKE 'OK%') AS "Пройдено" FROM results;
ROLLBACK;

SELECT (SELECT count(*) FROM srez.source) AS "Источники после отката",
       (SELECT count(*) FROM srez.vacancy) AS "Вакансии после отката";
