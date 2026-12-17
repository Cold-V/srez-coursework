-- ПСУД, ПР7. Запускать через psql.
\pset pager off
\pset footer off
\echo Q01
-- Последние подтверждённые вакансии российского сегмента с удалённым форматом.
SELECT v.external_id, v.title, v.city, v.published_on
FROM srez.vacancy v
JOIN srez.source s ON s.id = v.source_id
WHERE s.market_segment = 'ru' AND v.source_status = 'active' AND v.work_format = 'remote'
ORDER BY v.published_on DESC NULLS LAST, v.external_id;

\echo Q02
-- Показать, в каких источниках встречается один и тот же внешний ID.
SELECT s.code, v.external_id, v.title
FROM srez.vacancy v JOIN srez.source s ON s.id = v.source_id
WHERE v.external_id = '00042'
ORDER BY s.code;

\echo Q03
-- Подтверждённые вакансии с навыком Python с указанием источника.
SELECT s.code, v.external_id, v.title
FROM srez.skill k
JOIN srez.vacancy_skill vs ON vs.skill_id = k.id
JOIN srez.vacancy v ON v.id = vs.vacancy_id
JOIN srez.source s ON s.id = v.source_id
WHERE k.name = 'python' AND v.source_status = 'active'
ORDER BY s.code, v.external_id;

\echo Q04
-- Средние минимум и максимум по подтверждённым объявлениям с полным месячным диапазоном в рублях.
SELECT count(*) AS offers,
       round(avg(v.salary_min), 2) AS mean_min_rub,
       round(avg(v.salary_max), 2) AS mean_max_rub
FROM srez.vacancy v
JOIN srez.source s ON s.id = v.source_id
WHERE s.market_segment = 'ru' AND v.source_status = 'active'
  AND v.salary_currency = 'RUB' AND v.salary_period = 'month'
  AND v.salary_min IS NOT NULL AND v.salary_max IS NOT NULL;

\echo Q05
-- Состав сохранённой выборки по площадкам и статусам для сводки.
SELECT s.code, count(v.id) AS stored,
       count(*) FILTER (WHERE v.source_status = 'active') AS active,
       count(*) FILTER (WHERE v.source_status = 'closed') AS closed,
       count(v.id) FILTER (WHERE v.source_status IS NULL OR v.source_status = 'unknown') AS unconfirmed
FROM srez.source s LEFT JOIN srez.vacancy v ON v.source_id = s.id
GROUP BY s.id, s.code
ORDER BY s.code;

\echo Q06
-- Навыки, упомянутые как минимум в трёх подтверждённых вакансиях.
SELECT k.name, count(*) AS active_offers
FROM srez.skill k
JOIN srez.vacancy_skill vs ON vs.skill_id = k.id
JOIN srez.vacancy v ON v.id = vs.vacancy_id
WHERE v.source_status = 'active'
GROUP BY k.id, k.name
HAVING count(*) >= 3
ORDER BY active_offers DESC, k.name;

\echo Q07
-- Очередь перепроверки на 24 ноября, кроме уже подтверждённых закрытий.
WITH candidates AS (
    SELECT s.code, v.external_id, v.source_status_checked_at
    FROM srez.vacancy v JOIN srez.source s ON s.id = v.source_id
    WHERE v.source_status IS DISTINCT FROM 'closed'
)
SELECT code, external_id,
       source_status_checked_at AT TIME ZONE 'UTC' AS last_check_utc
FROM candidates
WHERE source_status_checked_at IS NULL
   OR source_status_checked_at < timestamptz '2026-11-24 00:00+00'
ORDER BY source_status_checked_at NULLS FIRST, code, external_id;

\echo Q08
-- Неудачные и частичные импорты с раздельным подсчётом ошибок и предупреждений.
SELECT s.code, r.parameters->>'fixture' AS run_name, r.status, r.received_count,
       count(i.id) FILTER (WHERE i.severity = 'error') AS errors,
       count(i.id) FILTER (WHERE i.severity = 'warning') AS warnings
FROM srez.import_run r
JOIN srez.source s ON s.id = r.source_id
LEFT JOIN srez.import_issue i ON i.run_id = r.id
WHERE r.status IN ('failed', 'partial')
GROUP BY s.code, r.id
ORDER BY r.started_at DESC, r.id DESC;

\echo Q09
-- Изменения подтверждённого статуса для объяснения, почему карточка исчезла из активной выдачи.
SELECT s.code, v.external_id, c.old_value, c.new_value, r.parameters->>'fixture' AS run_name
FROM srez.vacancy_change c
JOIN srez.vacancy v ON (v.id, v.source_id) = (c.vacancy_id, c.source_id)
JOIN srez.import_run r ON (r.id, r.source_id) = (c.run_id, c.source_id)
JOIN srez.source s ON s.id = c.source_id
WHERE c.field_name = 'source_status'
ORDER BY c.detected_at, s.code, v.external_id;

\echo Q10
-- Последний завершённый запуск для каждого источника, с учётом времени окончания.
WITH completed AS (
    SELECT r.*, row_number() OVER (
        PARTITION BY r.source_id ORDER BY r.finished_at DESC, r.id DESC
    ) AS recency
    FROM srez.import_run r
    WHERE r.finished_at IS NOT NULL
)
SELECT s.code, c.parameters->>'fixture' AS run_name, c.status,
       c.finished_at AT TIME ZONE 'UTC' AS finished_utc
FROM completed c JOIN srez.source s ON s.id = c.source_id
WHERE c.recency = 1
ORDER BY s.code;
