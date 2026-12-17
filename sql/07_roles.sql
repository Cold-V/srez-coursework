-- ПСУД, ПР9.
-- Выполняет владелец учебных объектов с правом создания ролей и передачи владельца.
BEGIN;

CREATE ROLE srez_reader NOLOGIN;
CREATE ROLE srez_operator NOLOGIN;
CREATE ROLE srez_service NOLOGIN NOINHERIT;

REVOKE ALL ON SCHEMA srez FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA srez FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA srez FROM PUBLIC;
REVOKE EXECUTE ON ALL ROUTINES IN SCHEMA srez FROM PUBLIC;

CREATE VIEW srez.catalog_vacancy WITH (security_barrier = true) AS
SELECT v.id, s.code AS source_code, s.market_segment, v.title, v.company, v.city,
       v.region, v.direction, v.work_format, v.employment, v.experience_years,
       v.salary_min, v.salary_max, v.salary_currency, v.salary_period,
       v.published_on, v.source_url,
       ARRAY(
           SELECT k.name
           FROM srez.vacancy_skill vs JOIN srez.skill k ON k.id = vs.skill_id
           WHERE vs.vacancy_id = v.id ORDER BY k.name
       ) AS skills
FROM srez.vacancy v JOIN srez.source s ON s.id = v.source_id
WHERE v.source_status = 'active';

GRANT USAGE ON SCHEMA srez TO srez_reader, srez_operator, srez_service;
GRANT SELECT ON srez.catalog_vacancy TO srez_reader, srez_operator;
GRANT SELECT ON srez.source, srez.import_run, srez.import_issue, srez.vacancy_change
    TO srez_operator;
GRANT EXECUTE ON FUNCTION srez.market_summary(text) TO srez_reader, srez_operator;
GRANT EXECUTE ON PROCEDURE srez.reserve_import(bigint, bigint, jsonb, bigint),
    srez.apply_confirmed_status(bigint, bigint, text, timestamptz) TO srez_operator;

-- Владелец процедур получает права только для их SQL-операций.
GRANT SELECT (id, code, name, market_segment) ON srez.source TO srez_service;
GRANT SELECT (id, source_id, source_status, source_status_checked_at),
    UPDATE (source_status, source_status_checked_at) ON srez.vacancy TO srez_service;
GRANT SELECT (id, source_id, status), INSERT (source_id, initiator_id, parameters),
    UPDATE (status) ON srez.import_run TO srez_service;
GRANT SELECT (id, admin_enabled) ON srez.user_account TO srez_service;
GRANT INSERT (vacancy_id, run_id, source_id, field_name, old_value, new_value, detected_at)
    ON srez.vacancy_change TO srez_service;
GRANT USAGE ON SEQUENCE srez.import_run_id_seq, srez.vacancy_change_id_seq TO srez_service;

ALTER FUNCTION srez.market_summary(text) OWNER TO srez_service;
ALTER PROCEDURE srez.reserve_import(bigint, bigint, jsonb, bigint) OWNER TO srez_service;
ALTER PROCEDURE srez.apply_confirmed_status(bigint, bigint, text, timestamptz) OWNER TO srez_service;

COMMIT;
