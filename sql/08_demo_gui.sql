-- ПР10. Расширение серверного API для воспроизводимой учебной загрузки.
BEGIN;

CREATE ROLE srez_web LOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE;
GRANT srez_reader, srez_operator TO srez_web WITH INHERIT FALSE, SET TRUE;

-- В учебном стенде оператор выполняет переходы через штатный триггер ПР8.
CREATE FUNCTION srez.demo_transition(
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
        (r.parameters->>'mode' = 'demo' AND (
            (r.status = 'queued' AND target IN ('running','failed'))
            OR (r.status = 'running' AND target IN ('success','partial','failed'))
        )) OR (
            r.parameters->>'fixture' = 'intl-status' AND r.status = 'running' AND target = 'success'
        )
    );
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Переход для этого запуска недоступен' USING ERRCODE = '55000';
    END IF;
END;
$$;

CREATE FUNCTION srez.demo_issue(
    run_id bigint, issue_stage text, issue_severity text, issue_message text, item_id text DEFAULT NULL
) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $$
    INSERT INTO srez.import_issue (run_id, stage, severity, message, external_id)
    SELECT r.id, issue_stage, issue_severity, issue_message, item_id
    FROM srez.import_run r
    WHERE r.id = run_id AND r.parameters->>'mode' = 'demo' AND r.status IN ('queued','running')
$$;

-- Одна операция сохраняет карточку, навыки и историю. Статус сверяется отдельно в ПР8.
CREATE FUNCTION srez.demo_save(run_id bigint, item jsonb) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    feed_id bigint;
    proposed srez.vacancy;
    previous srez.vacancy;
    item_id bigint;
    before_data jsonb;
    after_data jsonb;
    old_skills text[];
    new_skills text[];
    outcome text;
BEGIN
    SELECT r.source_id INTO feed_id
    FROM srez.import_run r
    WHERE r.id = run_id AND r.status = 'running' AND r.parameters->>'mode' = 'demo'
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ожидался активный учебный запуск' USING ERRCODE = '55000';
    END IF;
    proposed := jsonb_populate_record(NULL::srez.vacancy, item);
    SELECT array(SELECT DISTINCT x FROM jsonb_array_elements_text(item->'skills') AS x ORDER BY x)
    INTO new_skills;
    SELECT v.* INTO previous FROM srez.vacancy v
    WHERE v.source_id = feed_id AND v.external_id = proposed.external_id FOR UPDATE;
    IF NOT FOUND THEN
        INSERT INTO srez.vacancy (
            source_id, external_id, title, company, city, region, work_format,
            salary_min, salary_max, salary_currency, salary_period, published_on, source_url,
            first_fetched_at, last_fetched_at, source_status, source_status_checked_at
        ) VALUES (
            feed_id, proposed.external_id, proposed.title, proposed.company, proposed.city,
            proposed.region, proposed.work_format, proposed.salary_min, proposed.salary_max,
            proposed.salary_currency, proposed.salary_period, proposed.published_on,
            proposed.source_url, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, 'active', CURRENT_TIMESTAMP
        ) RETURNING id INTO item_id;
        outcome := 'new';
    ELSE
        item_id := previous.id;
        SELECT array(
            SELECT k.name FROM srez.vacancy_skill vs JOIN srez.skill k ON k.id = vs.skill_id
            WHERE vs.vacancy_id = item_id ORDER BY k.name
        ) INTO old_skills;
        before_data := to_jsonb(previous) || jsonb_build_object('skills', old_skills);
        after_data := to_jsonb(proposed) || jsonb_build_object('skills', new_skills);

        UPDATE srez.vacancy SET
            title = proposed.title, company = proposed.company, city = proposed.city,
            region = proposed.region, work_format = proposed.work_format,
            salary_min = proposed.salary_min, salary_max = proposed.salary_max,
            salary_currency = proposed.salary_currency, salary_period = proposed.salary_period,
            published_on = proposed.published_on, source_url = proposed.source_url,
            last_fetched_at = greatest(previous.last_fetched_at, CURRENT_TIMESTAMP)
        WHERE id = item_id;

        INSERT INTO srez.vacancy_change (
            vacancy_id, run_id, source_id, field_name, old_value, new_value, detected_at
        )
        SELECT item_id, run_id, feed_id, k, before_data->k, after_data->k, CURRENT_TIMESTAMP
        FROM unnest(ARRAY['title','company','city','region','work_format','salary_min',
            'salary_max','salary_currency','salary_period','published_on','source_url','skills']) AS key(k)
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

REVOKE EXECUTE ON FUNCTION srez.demo_transition(bigint,text,integer,bigint,bigint,bigint,bigint),
    srez.demo_issue(bigint,text,text,text,text), srez.demo_save(bigint,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION srez.demo_transition(bigint,text,integer,bigint,bigint,bigint,bigint),
    srez.demo_issue(bigint,text,text,text,text), srez.demo_save(bigint,jsonb) TO srez_operator;
GRANT SELECT (parameters), UPDATE (parameters,finished_at,pages,received_count,new_count,updated_count,skipped_count)
    ON srez.import_run TO srez_service;
GRANT SELECT ON srez.vacancy TO srez_service;
GRANT INSERT (source_id,external_id,title,company,city,region,work_format,salary_min,salary_max,
    salary_currency,salary_period,published_on,source_url,first_fetched_at,last_fetched_at,
    source_status,source_status_checked_at),
    UPDATE (title,company,city,region,work_format,salary_min,salary_max,salary_currency,
    salary_period,published_on,source_url,last_fetched_at) ON srez.vacancy TO srez_service;
GRANT SELECT, DELETE, INSERT ON srez.vacancy_skill TO srez_service;
GRANT SELECT, INSERT (name) ON srez.skill TO srez_service;
GRANT INSERT (run_id,stage,severity,message,external_id) ON srez.import_issue TO srez_service;
GRANT USAGE ON SEQUENCE srez.vacancy_id_seq, srez.skill_id_seq, srez.import_issue_id_seq TO srez_service;
ALTER FUNCTION srez.demo_transition(bigint,text,integer,bigint,bigint,bigint,bigint) OWNER TO srez_service;
ALTER FUNCTION srez.demo_issue(bigint,text,text,text,text) OWNER TO srez_service;
ALTER FUNCTION srez.demo_save(bigint,jsonb) OWNER TO srez_service;

COMMIT;
