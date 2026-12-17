-- ПСУД, ПР7. Весь набор вымышленный.
BEGIN;
SET LOCAL search_path = srez, pg_catalog;
SET LOCAL TIME ZONE 'UTC';

INSERT INTO source (code, name, base_url, adapter, market_segment)
VALUES ('trudvsem', 'Работа России (учебный)', 'https://example.invalid/ru', 'trudvsem-json', 'ru'),
       ('jobicy', 'Jobicy (учебный)', 'https://example.invalid/global', 'jobicy-json', 'intl');

INSERT INTO user_account (username, admin_enabled)
VALUES ('demo_ru_admin', true), ('demo_intl_admin', true), ('demo_disabled', false);

INSERT INTO skill (name)
VALUES ('python'), ('sql'), ('postgresql'), ('django'), ('docker'), ('excel'),
       ('tableau'), ('kubernetes'), ('javascript'), ('git');

WITH sample(code, external_id, title, company, city, region, work_format, direction,
            salary_min, salary_max, currency, period, published, status, checked, needed) AS (
    VALUES
    ('trudvsem', '00042', 'Инженер данных', 'Учебная команда Маяк', 'Москва', 'Москва', 'remote', 'Данные',
     150000, 210000, 'RUB', 'month', '2026-11-18', 'active', '2026-11-25 10:00+00', ARRAY['python','sql','postgresql']),
    ('trudvsem', '00043', 'Backend-разработчик Django', 'Учебная команда Горизонт', 'Москва', 'Москва', 'hybrid', 'Разработка',
     180000, 240000, 'RUB', 'month', '2026-11-21', 'active', '2026-11-26 10:00+00', ARRAY['python','django','postgresql','git']),
    ('trudvsem', '00044', 'Аналитик продукта', 'Учебная команда Парус', 'Казань', 'Татарстан', 'hybrid', 'Аналитика',
     100000, 145000, 'RUB', 'month', '2026-11-20', 'active', '2026-11-26 11:00+00', ARRAY['sql','excel']),
    ('trudvsem', '00045', 'Администратор PostgreSQL', 'Учебная команда Линия', 'Екатеринбург', 'Свердловская область', 'onsite', 'Инфраструктура',
     125000, NULL, 'RUB', 'month', '2026-11-12', 'active', '2026-11-22 12:00+00', ARRAY['postgresql','sql','docker']),
    ('trudvsem', '00046', 'Python-разработчик API', 'Учебная команда Старт', 'Санкт-Петербург', 'Санкт-Петербург', 'remote', 'Разработка',
     NULL, 195000, 'RUB', 'month', '2026-11-15', 'active', '2026-11-25 09:00+00', ARRAY['python','django','docker']),
    ('trudvsem', '00047', 'Аналитик отчётности', 'Учебная команда Сводка', 'Москва', 'Москва', 'onsite', 'Аналитика',
     NULL, NULL, NULL, NULL, '2026-11-10', 'closed', '2026-11-22 09:02+00', ARRAY['sql','excel','tableau']),
    ('trudvsem', '00048', 'Инженер платформы', 'Учебная команда Модуль', 'Новосибирск', 'Новосибирская область', 'remote', 'Инфраструктура',
     190000, 240000, 'RUB', NULL, '2026-11-16', 'unknown', '2026-11-18 10:00+00', ARRAY['docker','kubernetes']),
    ('trudvsem', '00049', 'Специалист поддержки BI', 'Учебная команда Контур', 'Казань', 'Татарстан', 'onsite', 'Аналитика',
     NULL, NULL, NULL, NULL, '2026-11-09', NULL, NULL, ARRAY['sql','tableau']),
    ('trudvsem', '00050', 'Разработчик интерфейсов', 'Учебная команда Спектр', 'Москва', 'Москва', 'remote', 'Разработка',
     130000, 170000, 'RUB', 'month', '2026-11-22', 'active', '2026-11-27 09:00+00', ARRAY['javascript','git']),
    ('trudvsem', '00051', 'Стажёр аналитики', 'Учебная команда Точка', 'Казань', 'Татарстан', 'hybrid', 'Аналитика',
     50000, 70000, 'RUB', 'month', '2026-11-23', 'active', '2026-11-27 13:00+00', ARRAY['excel']),
    ('jobicy', '00042', 'Data Platform Engineer', 'Training North', 'Berlin', 'Germany', 'remote', 'Данные',
     70000, 92000, 'EUR', 'year', '2026-11-20', 'active', '2026-11-27 07:00+00', ARRAY['python','postgresql','docker']),
    ('jobicy', '00053', 'Analytics Engineer', 'Training Orbit', 'Warsaw', 'Poland', 'remote', 'Аналитика',
     4000, 6200, 'USD', 'month', '2026-11-18', 'active', '2026-11-25 08:00+00', ARRAY['sql','python','tableau']),
    ('jobicy', '00054', 'Django Developer', 'Training Corner', 'Tallinn', 'Estonia', 'remote', 'Разработка',
     NULL, NULL, NULL, NULL, '2026-11-21', 'active', '2026-11-27 08:00+00', ARRAY['python','django','git']),
    ('jobicy', '00055', 'Cloud Engineer', 'Training Kite', 'Prague', 'Czechia', 'remote', 'Инфраструктура',
     54000, 72000, 'EUR', 'year', '2026-11-11', 'closed', '2026-11-21 09:02+00', ARRAY['docker','kubernetes']),
    ('jobicy', '00056', 'Business Intelligence Analyst', 'Training Field', 'Riga', 'Latvia', 'remote', 'Аналитика',
     3500, NULL, 'USD', 'month', '2026-11-14', NULL, NULL, ARRAY['sql','tableau']),
    ('jobicy', '00057', 'Frontend Developer', 'Training Cedar', 'Madrid', 'Spain', 'remote', 'Разработка',
     3200, 4600, 'EUR', 'month', '2026-11-23', 'active', '2026-11-27 08:00+00', ARRAY['javascript','git']),
    ('jobicy', '00058', 'Reliability Engineer', 'Training Finch', 'Helsinki', 'Finland', 'remote', 'Инфраструктура',
     61000, 82000, 'EUR', 'year', '2026-11-15', 'unknown', '2026-11-21 09:02+00', ARRAY['docker','kubernetes']),
    ('jobicy', '00059', 'Data Quality Engineer', 'Training Lake', 'Berlin', 'Germany', 'remote', 'Данные',
     55, 75, 'EUR', 'hour', '2026-11-26', 'active', '2026-11-28 08:00+00', ARRAY['sql','python','postgresql'])
), new_vacancy AS (
    INSERT INTO vacancy (
        source_id, external_id, title, company, city, region, work_format, direction,
        salary_min, salary_max, salary_currency, salary_period, published_on, source_status,
        source_status_checked_at, source_url, first_fetched_at, last_fetched_at
    )
    SELECT s.id, f.external_id, f.title, f.company, f.city, f.region, f.work_format, f.direction,
           f.salary_min, f.salary_max, f.currency, f.period, f.published::date, f.status,
           f.checked::timestamptz, s.base_url || '/' || f.external_id,
           f.published::date + interval '1 day',
           COALESCE(f.checked::timestamptz, f.published::date + interval '1 day')
    FROM sample f JOIN source s ON s.code = f.code
    RETURNING id, source_id, external_id
)
INSERT INTO vacancy_skill (vacancy_id, skill_id)
SELECT v.id, sk.id
FROM new_vacancy v
JOIN source s ON s.id = v.source_id
JOIN sample f ON f.code = s.code AND f.external_id = v.external_id
CROSS JOIN LATERAL unnest(f.needed) AS wanted(name)
JOIN skill sk ON sk.name = wanted.name;

INSERT INTO import_run (
    source_id, initiator_id, parameters, status, started_at, finished_at, pages,
    received_count, new_count, updated_count, skipped_count
)
SELECT s.id, u.id, jsonb_build_object('fixture', f.fixture), f.status,
       f.started::timestamptz,
       CASE WHEN f.status IN ('success','partial','failed') THEN f.started::timestamptz + interval '6 minutes' END,
       f.pages, f.received, f.created, f.changed, f.same
FROM (VALUES
    ('trudvsem','demo_ru_admin','ru-initial','success','2026-11-19 09:00+00',2,9,7,0,2),
    ('trudvsem','demo_ru_admin','ru-recheck','partial','2026-11-22 09:00+00',1,5,2,2,0),
    ('trudvsem','demo_ru_admin','ru-retry','success','2026-11-27 09:00+00',1,8,1,3,4),
    ('jobicy','demo_intl_admin','intl-initial','success','2026-11-21 09:00+00',2,9,7,2,0),
    ('jobicy','demo_intl_admin','intl-timeout','failed','2026-11-24 09:00+00',0,0,0,0,0),
    ('jobicy','demo_intl_admin','intl-retry','partial','2026-11-28 09:00+00',1,5,1,2,1),
    ('jobicy','demo_intl_admin','intl-status','running','2026-11-29 09:00+00',0,0,0,0,0)
) f(code, username, fixture, status, started, pages, received, created, changed, same)
JOIN source s ON s.code = f.code
JOIN user_account u ON u.username = f.username;

INSERT INTO import_issue (run_id, stage, severity, message, external_id, occurred_at)
SELECT r.id, f.stage, f.severity, f.message, f.external_id, r.started_at + interval '1 minute'
FROM (VALUES
    ('ru-recheck','normalize','warning','Период оплаты не указан','00048'),
    ('ru-recheck','normalize','error','Отсутствует заголовок','00400'),
    ('ru-retry','normalize','warning','Поле опыта отсутствует','00050'),
    ('intl-timeout','fetch','error','Истёк срок ожидания ответа',NULL),
    ('intl-retry','normalize','warning','Валюта суммы не указана','00054'),
    ('intl-retry','persist','error','Запись отклонена ограничением целостности','00500')
) f(fixture, stage, severity, message, external_id)
JOIN import_run r ON r.parameters->>'fixture' = f.fixture;

INSERT INTO vacancy_change (vacancy_id, run_id, source_id, field_name, old_value, new_value, detected_at)
SELECT v.id, r.id, r.source_id, f.field_name, f.was::jsonb, f.became::jsonb, r.started_at + interval '2 minutes'
FROM (VALUES
    ('ru-recheck','00047','source_status','"active"','"closed"'),
    ('ru-recheck','00045','salary_min','115000','125000'),
    ('ru-retry','00042','salary_max','195000','210000'),
    ('ru-retry','00043','work_format','"onsite"','"hybrid"'),
    ('intl-initial','00055','source_status','"active"','"closed"'),
    ('intl-retry','00053','salary_max','5600','6200'),
    ('intl-initial','00058','source_status','"active"','"unknown"')
) f(fixture, external_id, field_name, was, became)
JOIN import_run r ON r.parameters->>'fixture' = f.fixture
JOIN vacancy v ON v.source_id = r.source_id AND v.external_id = f.external_id;

COMMIT;
