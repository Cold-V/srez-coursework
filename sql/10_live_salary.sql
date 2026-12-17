-- v1.1.0. psql -v dataset_mode=real is reserved for an empty, separately initialized real database.
\if :{?dataset_mode}
\else
\set dataset_mode demo
\endif
BEGIN;

CREATE TABLE srez.dataset (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    mode text NOT NULL CHECK (mode IN ('demo', 'real'))
);
INSERT INTO srez.dataset (mode) VALUES (:'dataset_mode');
DO $$
BEGIN
    IF (SELECT mode FROM srez.dataset) = 'real'
       AND (EXISTS (SELECT 1 FROM srez.vacancy) OR EXISTS (SELECT 1 FROM srez.import_run)) THEN
        RAISE EXCEPTION 'Реальный режим требует пустой базы без учебных вакансий и запусков';
    END IF;
END;
$$;

-- An official snapshot requested for 2026-11-29, for repeatable offline runs only.
CREATE FUNCTION srez.demo_exchange(p_currency text)
RETURNS TABLE (fx_value numeric, fx_nominal integer, fx_date date)
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $$
    SELECT q.value, 1, DATE '2026-11-28'
    FROM (VALUES ('USD', 82.2732), ('EUR', 90.2948)) AS q(code, value)
    WHERE q.code = p_currency
$$;

DROP VIEW srez.catalog_vacancy;
ALTER TABLE srez.vacancy
    ALTER COLUMN salary_min TYPE numeric,
    ALTER COLUMN salary_max TYPE numeric,
    ADD COLUMN salary_source jsonb,
    ADD COLUMN fx_value numeric,
    ADD COLUMN fx_nominal integer,
    ADD COLUMN fx_date date,
    ADD CONSTRAINT vacancy_fx_complete CHECK (
        num_nonnulls(fx_value, fx_nominal, fx_date) = 0 OR
        (num_nonnulls(fx_value, fx_nominal, fx_date) = 3 AND fx_value > 0
         AND fx_nominal > 0 AND isfinite(fx_date)
         AND salary_currency IS NOT NULL AND salary_currency <> 'RUB')
    );

CREATE FUNCTION srez.salary_rub(p_amount numeric, p_currency text, p_value numeric,
                                p_nominal integer, p_divisor integer)
RETURNS numeric LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path = pg_catalog, pg_temp AS $$
    SELECT round(
        CASE WHEN p_currency = 'RUB' THEN p_amount / p_divisor
             ELSE p_amount * p_value / (p_nominal::numeric * p_divisor) END, 2
    )
$$;

CREATE FUNCTION srez.month_divisor(p_period text) RETURNS integer
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog, pg_temp AS $$
    SELECT CASE
        WHEN p_period IN ('month', 'monthly') THEN 1
        WHEN p_period IN ('year', 'yearly', 'annual', 'annually') THEN 12
    END
$$;

ALTER TABLE srez.vacancy
    ADD COLUMN salary_min_rub numeric GENERATED ALWAYS AS
        (srez.salary_rub(salary_min, salary_currency, fx_value, fx_nominal, 1)) STORED,
    ADD COLUMN salary_max_rub numeric GENERATED ALWAYS AS
        (srez.salary_rub(salary_max, salary_currency, fx_value, fx_nominal, 1)) STORED,
    ADD COLUMN salary_min_rub_month numeric GENERATED ALWAYS AS
        (srez.salary_rub(salary_min, salary_currency, fx_value, fx_nominal, srez.month_divisor(salary_period))) STORED,
    ADD COLUMN salary_max_rub_month numeric GENERATED ALWAYS AS
        (srez.salary_rub(salary_max, salary_currency, fx_value, fx_nominal, srez.month_divisor(salary_period))) STORED;

UPDATE srez.vacancy v SET fx_value = x.fx_value, fx_nominal = x.fx_nominal, fx_date = x.fx_date
FROM srez.vacancy old CROSS JOIN LATERAL srez.demo_exchange(old.salary_currency) x
WHERE v.id = old.id AND (SELECT mode FROM srez.dataset) = 'demo';

GRANT SELECT ON srez.dataset TO srez_reader, srez_operator, srez_service;
GRANT INSERT (direction, employment, salary_source, fx_value, fx_nominal, fx_date),
      UPDATE (direction, employment, salary_source, fx_value, fx_nominal, fx_date) ON srez.vacancy TO srez_service;
REVOKE EXECUTE ON FUNCTION srez.demo_exchange(text), srez.salary_rub(numeric,text,numeric,integer,integer),
    srez.month_divisor(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION srez.demo_exchange(text) TO srez_operator;
GRANT EXECUTE ON FUNCTION srez.salary_rub(numeric,text,numeric,integer,integer),
    srez.month_divisor(text) TO srez_service;

CREATE VIEW srez.catalog_vacancy WITH (security_barrier = true) AS
SELECT v.id, s.code AS source_code, s.market_segment, v.title, v.company, v.city,
       v.region, v.direction, v.work_format, v.employment, v.experience_years,
       v.salary_min, v.salary_max, v.salary_currency, v.salary_period,
       v.published_on, v.source_url, v.last_fetched_at,
       v.salary_min_rub, v.salary_max_rub, v.salary_min_rub_month, v.salary_max_rub_month,
       ARRAY(
           SELECT k.name
           FROM srez.vacancy_skill vs JOIN srez.skill k ON k.id = vs.skill_id
           WHERE vs.vacancy_id = v.id ORDER BY k.name
       ) AS skills
FROM srez.vacancy v JOIN srez.source s ON s.id = v.source_id
WHERE v.source_status = 'active';

CREATE OR REPLACE FUNCTION srez.demo_transition(
    run_id bigint, target text, page_count integer DEFAULT 0, received bigint DEFAULT 0,
    inserted bigint DEFAULT 0, updated bigint DEFAULT 0, skipped bigint DEFAULT 0
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    UPDATE srez.import_run r
    SET status = target,
        parameters = CASE WHEN r.status = 'queued' AND target = 'failed'
            THEN r.parameters || '{"cancelled":true}'::jsonb ELSE r.parameters END,
        finished_at = CASE WHEN target = 'running' THEN NULL ELSE CURRENT_TIMESTAMP END,
        pages = page_count, received_count = received, new_count = inserted,
        updated_count = updated, skipped_count = skipped
    WHERE r.id = run_id AND (
        (r.parameters->>'mode' = (SELECT mode FROM srez.dataset) AND (
            (r.status = 'queued' AND target IN ('running','failed'))
            OR (r.status = 'running' AND target IN ('success','partial','failed'))
        )) OR (
            (SELECT mode FROM srez.dataset) = 'demo' AND r.parameters->>'fixture' = 'intl-status' AND r.status = 'running' AND target = 'success'
        )
    );
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Переход для этого запуска недоступен' USING ERRCODE = '55000';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION srez.demo_issue(
    run_id bigint, issue_stage text, issue_severity text, issue_message text, item_id text DEFAULT NULL
) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $$
    INSERT INTO srez.import_issue (run_id, stage, severity, message, external_id)
    SELECT r.id, issue_stage, issue_severity, issue_message, item_id
    FROM srez.import_run r
    WHERE r.id = run_id AND r.parameters->>'mode' = (SELECT mode FROM srez.dataset) AND r.status IN ('queued','running')
$$;

-- Одна операция сохраняет карточку, навыки и историю. Статус сверяется отдельно в ПР8.
CREATE OR REPLACE FUNCTION srez.demo_save(run_id bigint, item jsonb) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    feed_id bigint;
    proposed srez.vacancy;
    previous srez.vacancy;
    persisted srez.vacancy;
    item_id bigint;
    before_data jsonb;
    after_data jsonb;
    old_skills text[];
    new_skills text[];
    outcome text;
BEGIN
    SELECT r.source_id INTO feed_id
    FROM srez.import_run r
    WHERE r.id = run_id AND r.status = 'running' AND r.parameters->>'mode' = (SELECT mode FROM srez.dataset)
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ожидался активный запуск для текущего набора данных' USING ERRCODE = '55000';
    END IF;
    proposed := jsonb_populate_record(NULL::srez.vacancy, item);
    IF (SELECT mode FROM srez.dataset) = 'real' AND
       (proposed.source_url IS NULL OR proposed.published_on IS NULL) THEN
        RAISE EXCEPTION 'Реальная карточка требует ссылки и даты публикации' USING ERRCODE = '23514';
    END IF;
    SELECT array(SELECT DISTINCT x FROM jsonb_array_elements_text(item->'skills') AS x ORDER BY x)
    INTO new_skills;
    SELECT v.* INTO previous FROM srez.vacancy v
    WHERE v.source_id = feed_id AND v.external_id = proposed.external_id FOR UPDATE;
    IF NOT FOUND THEN
        INSERT INTO srez.vacancy (
            source_id, external_id, title, company, city, region, work_format, direction, employment,
            salary_min, salary_max, salary_currency, salary_period, published_on, source_url,
            salary_source, fx_value, fx_nominal, fx_date,
            first_fetched_at, last_fetched_at, source_status, source_status_checked_at
        ) VALUES (
            feed_id, proposed.external_id, proposed.title, proposed.company, proposed.city,
            proposed.region, proposed.work_format, proposed.direction, proposed.employment, proposed.salary_min, proposed.salary_max,
            proposed.salary_currency, proposed.salary_period, proposed.published_on,
            proposed.source_url, proposed.salary_source, proposed.fx_value, proposed.fx_nominal, proposed.fx_date,
            CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, 'active', CURRENT_TIMESTAMP
        ) RETURNING id INTO item_id;
        outcome := 'new';
    ELSE
        item_id := previous.id;
        SELECT array(
            SELECT k.name FROM srez.vacancy_skill vs JOIN srez.skill k ON k.id = vs.skill_id
            WHERE vs.vacancy_id = item_id ORDER BY k.name
        ) INTO old_skills;
        before_data := to_jsonb(previous) || jsonb_build_object('skills', old_skills);
        -- A temporary CBR failure cannot clear an already applicable official quote.
        IF proposed.fx_date IS NULL AND (previous.salary_currency, previous.published_on)
             IS NOT DISTINCT FROM (proposed.salary_currency, proposed.published_on)
             AND (proposed.salary_min IS NOT NULL OR proposed.salary_max IS NOT NULL) THEN
            proposed.fx_value := previous.fx_value;
            proposed.fx_nominal := previous.fx_nominal;
            proposed.fx_date := previous.fx_date;
        END IF;

        UPDATE srez.vacancy SET
            title = proposed.title, company = proposed.company, city = proposed.city,
            region = proposed.region, work_format = proposed.work_format,
            direction = coalesce(proposed.direction, previous.direction),
            employment = coalesce(proposed.employment, previous.employment),
            salary_source = proposed.salary_source, fx_value = proposed.fx_value,
            fx_nominal = proposed.fx_nominal, fx_date = proposed.fx_date,
            salary_min = proposed.salary_min, salary_max = proposed.salary_max,
            salary_currency = proposed.salary_currency, salary_period = proposed.salary_period,
            published_on = proposed.published_on, source_url = proposed.source_url,
            last_fetched_at = greatest(previous.last_fetched_at, CURRENT_TIMESTAMP)
        WHERE id = item_id
        RETURNING * INTO persisted;
        after_data := to_jsonb(persisted) || jsonb_build_object('skills', new_skills);

        INSERT INTO srez.vacancy_change (
            vacancy_id, run_id, source_id, field_name, old_value, new_value, detected_at
        )
        SELECT item_id, run_id, feed_id, k, before_data->k, after_data->k, CURRENT_TIMESTAMP
        FROM unnest(ARRAY['title','company','city','region','work_format','salary_min',
             'salary_max','salary_currency','salary_period','salary_min_rub_month','salary_max_rub_month',
            'salary_source','fx_value','fx_nominal','fx_date','direction','employment','published_on','source_url','skills' ]) AS key(k)
        WHERE before_data->k IS DISTINCT FROM after_data->k;
        outcome := CASE WHEN FOUND THEN 'updated' ELSE 'skipped' END;
    END IF;
    IF new_skills IS DISTINCT FROM old_skills THEN
        DELETE FROM srez.vacancy_skill WHERE vacancy_id = item_id;
        INSERT INTO srez.skill(name) SELECT unnest(new_skills) ON CONFLICT (name) DO NOTHING;
        INSERT INTO srez.vacancy_skill(vacancy_id, skill_id)
        SELECT item_id, id FROM srez.skill WHERE name = ANY (new_skills);
    END IF;
    RETURN outcome;
END;
$$;


GRANT SELECT ON srez.catalog_vacancy TO srez_reader, srez_operator;

-- One bounded batch of least recently checked listings per operator run.
CREATE VIEW srez.jobicy_status_candidates WITH (security_barrier = true) AS
SELECT v.id, v.external_id, v.source_status, v.source_status_checked_at
FROM srez.vacancy v JOIN srez.source s ON s.id = v.source_id
WHERE (SELECT mode FROM srez.dataset) = 'real' AND s.code = 'jobicy'
  AND v.external_id ~ '^[1-9][0-9]*$';
GRANT SELECT ON srez.jobicy_status_candidates TO srez_operator;

CREATE FUNCTION srez.check_run_dataset() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF NEW.parameters->>'mode' IS DISTINCT FROM (SELECT mode FROM srez.dataset) THEN
        RAISE EXCEPTION 'Режим запуска не соответствует базе' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER check_run_dataset BEFORE INSERT ON srez.import_run
FOR EACH ROW EXECUTE FUNCTION srez.check_run_dataset();
REVOKE EXECUTE ON FUNCTION srez.check_run_dataset() FROM PUBLIC;

COMMIT;
