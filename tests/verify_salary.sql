DO $$
BEGIN
    IF srez.salary_rub(100, 'USD', 82.2732, 1, 12) <> 685.61 OR
       srez.salary_rub(100, 'JPY', 45.51, 100, 1) <> 45.51 OR
       srez.salary_rub(NULL, 'RUB', NULL, NULL, 1) IS NOT NULL OR
       srez.salary_rub(1, 'USD', NULL, NULL, 1) IS NOT NULL OR
       srez.month_divisor('hourly') IS NOT NULL THEN
        RAISE EXCEPTION 'Проверка расчёта рублёвых сумм не пройдена';
    END IF;
    IF EXISTS (
        SELECT 1 FROM srez.catalog_vacancy
        WHERE (salary_min_rub_month IS NOT NULL OR salary_max_rub_month IS NOT NULL)
          AND (srez.month_divisor(salary_period) IS NULL
               OR salary_currency <> 'RUB' AND salary_min_rub IS NULL AND salary_max_rub IS NULL)
    ) THEN
        RAISE EXCEPTION 'Несопоставимая зарплата в месячном наборе';
    END IF;
    IF (SELECT count(*) FROM srez.catalog_vacancy
        WHERE salary_min_rub_month IS NOT NULL OR salary_max_rub_month IS NOT NULL) <> 10 THEN
        RAISE EXCEPTION 'Неожиданное число сопоставимых зарплат в исходном демо';
    END IF;
    BEGIN
        INSERT INTO srez.import_run (source_id, initiator_id, parameters)
        VALUES (1, 1, '{"mode":"real"}');
        RAISE EXCEPTION 'Проверка режима базы не сработала';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
    RAISE NOTICE 'v1.1: денежная арифметика, сопоставимость и защита режима проверены';
END;
$$;
