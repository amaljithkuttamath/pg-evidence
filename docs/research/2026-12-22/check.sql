-- Run setup.sql, baseline/wrapper.sql and this file in one session.
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT current_user, current_setting('statement_timeout');
SELECT evidence_id AS first_id FROM probe.spans ORDER BY evidence_id LIMIT 1 \gset
SELECT set_config('probe.first_id', :'first_id', true);
RESET ROLE;
SET LOCAL ROLE probe_denied;
DO $$
DECLARE
    id uuid := current_setting('probe.first_id')::uuid;
BEGIN
    BEGIN
        PERFORM evidence.query('probe', '{"nodes":[{"id":"q","op":"literal","text":"hit"}],"output":"q"}');
        RAISE EXCEPTION 'unauthorized search';
    EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'extension search %', SQLSTATE;
    END;
    BEGIN
        PERFORM evidence.resolve('probe', id);
        RAISE EXCEPTION 'unauthorized resolution';
    EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'extension resolve %', SQLSTATE;
    END;
    BEGIN
        EXECUTE 'EXECUTE baseline_literal(''hit'',1,12,65536)';
        RAISE EXCEPTION 'unauthorized SQL search';
    EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'SQL search %', SQLSTATE;
    END;
    BEGIN
        EXECUTE format('EXECUTE baseline_resolve(%L)', id);
        RAISE EXCEPTION 'unauthorized SQL resolution';
    EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'SQL resolve %', SQLSTATE;
    END;
END $$;

SET LOCAL ROLE probe_reader;
DO $$
DECLARE
    k int;
    req jsonb;
    full_ext text;
    full_sql text;
    hit jsonb;
    citation jsonb;
    resolved_sql text;
    ext_min int;
    sql_min int;
    budget int;
    ext text;
    ctl text;
    detail text;
    arm text;
    n int;
BEGIN
    FOREACH k IN ARRAY ARRAY[1,10] LOOP
        req := jsonb_build_object('nodes', jsonb_build_array(jsonb_build_object(
            'id','q','op','literal','text','hit','limit',k)), 'output','q','excerpt_bytes',12);
        full_ext := evidence.query('probe', req)::text;
        EXECUTE format('EXECUTE baseline_literal(''hit'',%s,12,65536)', k) INTO STRICT full_sql;
        IF jsonb_array_length(full_ext::jsonb->'results') IS DISTINCT FROM k
           OR full_ext::jsonb->'results' IS DISTINCT FROM full_sql::jsonb->'results' THEN
            RAISE EXCEPTION 'unbounded result mismatch';
        END IF;
        FOR i IN 0..k-1 LOOP
            hit := full_ext::jsonb->'results'->i;
            citation := evidence.resolve('probe', (hit->>'evidence_id')::uuid)::jsonb;
            EXECUTE format('EXECUTE baseline_resolve(%L)', hit->>'evidence_id') INTO STRICT resolved_sql;
            IF hit->>'path' IS DISTINCT FROM 'doc/' || lpad((i+1)::text,2,'0')
               OR hit->>'excerpt' IS DISTINCT FROM E'hit "é"\r\n'
               OR hit->>'excerpt_truncated' IS DISTINCT FROM 'true'
               OR citation->>'text' IS DISTINCT FROM E'hit "é"\r\n😀'
               OR citation->>'verified' IS DISTINCT FROM 'true'
               OR citation->>'status' IS DISTINCT FROM 'current'
               OR citation->>'version_id' IS DISTINCT FROM hit->>'version_id'
               OR citation->>'evidence_id' IS DISTINCT FROM hit->>'evidence_id'
               OR NOT (citation @> resolved_sql::jsonb)
               OR resolved_sql::jsonb->>'verified' IS DISTINCT FROM 'true' THEN
                RAISE EXCEPTION 'bad citation at position %', i;
            END IF;
        END LOOP;

        -- Measure raw text before JSONB normalization. SQL charges each item
        -- one separator plus its original JSON bytes, then reserves 256 bytes.
        ext_min := octet_length(full_ext);
        SELECT 256 + sum(1 + octet_length(value::text)) INTO sql_min
            FROM json_array_elements(full_sql::json->'results');
        RAISE NOTICE 'k=% full extension bytes=% full SQL bytes=% SQL admission=%',
            k, ext_min, octet_length(full_sql), sql_min;
        FOR budget IN SELECT DISTINCT b FROM unnest(ARRAY[
            255,256,octet_length(full_sql),ext_min-1,ext_min,ext_min+1,
            sql_min-1,sql_min,sql_min+1]) b ORDER BY b LOOP
            BEGIN
                ext := evidence.query('probe', req || jsonb_build_object('max_response_bytes',budget))::text;
            EXCEPTION WHEN SQLSTATE '54000' THEN
                GET STACKED DIAGNOSTICS detail = PG_EXCEPTION_DETAIL;
                IF budget > 256 OR detail::jsonb->>'reason' IS DISTINCT FROM 'response_envelope_too_large'
                    THEN RAISE; END IF;
                ext := NULL;
            END;
            EXECUTE format('EXECUTE baseline_literal(''hit'',%s,12,%s)', k, budget) INTO STRICT ctl;
            IF (ext IS NULL) <> (budget <= 256) OR (ctl IS NULL) <> (budget < 256) THEN
                RAISE EXCEPTION 'unexpected envelope outcome';
            END IF;
            FOREACH arm IN ARRAY ARRAY[ext,ctl] LOOP
                CONTINUE WHEN arm IS NULL;
                n := jsonb_array_length(arm::jsonb->'results');
                IF n IS NULL OR octet_length(arm) > budget
                   OR (arm::jsonb#>>'{truncation,returned}')::int IS DISTINCT FROM n
                   OR (arm::jsonb#>>'{truncation,dropped_for_budget}')::int IS DISTINCT FROM k-n
                   OR arm::jsonb->'results' IS DISTINCT FROM
                        (SELECT coalesce(jsonb_agg(value ORDER BY pos),'[]'::jsonb)
                         FROM jsonb_array_elements(full_ext::jsonb->'results') WITH ORDINALITY r(value,pos)
                         WHERE pos <= n) THEN
                    RAISE EXCEPTION 'invalid prefix or byte count at %', budget;
                END IF;
            END LOOP;
            IF (ext IS NOT DISTINCT FROM full_ext) <> (budget >= ext_min)
               OR (ctl IS NOT DISTINCT FROM full_sql) <> (budget >= sql_min) THEN
                RAISE EXCEPTION 'unexpected full response boundary';
            END IF;
            RAISE NOTICE 'budget=% extension rows/bytes=%/% SQL rows/bytes=%/%', budget,
                coalesce(ext::jsonb#>>'{truncation,returned}','54000'), octet_length(ext),
                ctl::jsonb#>>'{truncation,returned}', octet_length(ctl);
        END LOOP;
    END LOOP;
END $$;
ROLLBACK;
\echo BUDGET_CHECK_OK
