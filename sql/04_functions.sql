-- ПСУД, ПР8.
BEGIN;

CREATE FUNCTION srez.market_summary(p_segment text)
RETURNS TABLE (source_code text, source_name text, stored bigint, active bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT s.code, s.name, count(v.id),
           count(v.id) FILTER (WHERE v.source_status = 'active')
    FROM srez.source s
    LEFT JOIN srez.vacancy v ON v.source_id = s.id
    WHERE s.market_segment = p_segment
    GROUP BY s.id, s.code, s.name
    ORDER BY s.code
$$;

REVOKE EXECUTE ON FUNCTION srez.market_summary(text) FROM PUBLIC;
COMMIT;
