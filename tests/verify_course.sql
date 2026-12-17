\pset pager off
BEGIN;
DO $$
DECLARE
    working bigint := (SELECT id FROM srez.import_run WHERE parameters->>'fixture'='intl-status');
    completed bigint := (SELECT min(id) FROM srez.import_run WHERE status='success');
    candidate srez.vacancy%ROWTYPE;
    ru bigint := (SELECT id FROM srez.source WHERE code='trudvsem');
    pending bigint;
    history_id bigint;
BEGIN
    SELECT * INTO STRICT candidate FROM srez.vacancy WHERE external_id='00054';
    CALL srez.reserve_import(ru, 1, '{}', pending);
    INSERT INTO srez.import_issue(run_id,stage,severity,message) VALUES (pending,'fetch','warning','Отмена в очереди');
    INSERT INTO srez.import_issue(run_id,stage,severity,message) VALUES (working,'normalize','error','Тест данных');
    RAISE NOTICE 'K01 OK: предупреждение в очереди и ошибка нормализации в работе приняты';
    BEGIN
        INSERT INTO srez.import_issue(run_id,stage,severity,message) VALUES (pending,'persist','error','Тест');
        RAISE EXCEPTION 'K02: ошибку сохранения записали до начала обработки';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'K02 OK: стадия persist в очереди отклонена (23514)'; END;
    BEGIN
        INSERT INTO srez.import_issue(run_id,stage,severity,message) VALUES (completed,'fetch','error','Тест');
        RAISE EXCEPTION 'K03: принято позднее событие';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'K03 OK: событие завершённого запуска отклонено (23514)'; END;
    BEGIN
        INSERT INTO srez.import_issue(run_id,stage,severity,message,occurred_at) VALUES (working,'fetch','error','Тест','2000-01-01');
        RAISE EXCEPTION 'K04: время события раньше начала запуска';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'K04 OK: событие до начала запуска отклонено (23514)'; END;
    BEGIN
        INSERT INTO srez.vacancy_change(vacancy_id,source_id,run_id,field_name,old_value,new_value)
        VALUES(candidate.id,candidate.source_id,pending,'title','"A"','"B"');
        RAISE EXCEPTION 'K05: история чужого источника принята';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'K05 OK: история вне действующего запуска своего источника отклонена (23514)'; END;
    BEGIN
        INSERT INTO srez.vacancy_change(vacancy_id,source_id,run_id,field_name,old_value,new_value)
        VALUES(candidate.id,candidate.source_id,working,'source_status','"active"','"closed"');
        RAISE EXCEPTION 'K06: ложный снимок статуса принят';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'K06 OK: подтверждённый статус и снимок истории должны совпадать (23514)'; END;
    CALL srez.apply_confirmed_status(working,candidate.id,'closed',CURRENT_TIMESTAMP);
    SELECT id INTO STRICT history_id FROM srez.vacancy_change WHERE run_id=working AND vacancy_id=candidate.id AND field_name='source_status';
    BEGIN
        UPDATE srez.vacancy_change SET field_name='title' WHERE id=history_id;
        RAISE EXCEPTION 'K07: история изменена';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN RAISE NOTICE 'K07 OK: редактирование зарегистрированной истории запрещено (55000)'; END;
    BEGIN
        DELETE FROM srez.vacancy_change WHERE id=history_id;
        RAISE EXCEPTION 'K08: история удалена';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN RAISE NOTICE 'K08 OK: удаление зарегистрированной истории запрещено (55000)'; END;
    IF has_function_privilege('srez_reader','srez.set_run_note(bigint,text,text)','EXECUTE') OR
        NOT has_function_privilege('srez_operator','srez.set_run_note(bigint,text,text)','EXECUTE') THEN
        RAISE EXCEPTION 'K09: роли примечания не соответствуют матрице прав';
    END IF;
    RAISE NOTICE 'K09 OK: процедура примечаний доступна только оператору из двух пользовательских ролей';
END;
$$;
ROLLBACK;
