-- Disposable database, baseline/schema.sql and wrapper.sql loaded for plain.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL statement_timeout = '10s';
SELECT extname, extversion FROM pg_extension ORDER BY extname;
DO $$
DECLARE
    body text;
    budget int;
    staged jsonb;
    published jsonb;
    response jsonb;
    citation jsonb;
BEGIN
    IF EXISTS (SELECT FROM pg_extension WHERE extname = 'pg_evidence') THEN
        RAISE EXCEPTION 'expected an independent database';
    END IF;
    FOR i IN 1..2 LOOP
        body := CASE i WHEN 1 THEN 'hit' ELSE 'hit😀' END;
        EXECUTE format('EXECUTE baseline_stage(%L,%L,%L,%L,0,ARRAY[0],ARRAY[%L]::int[])',
            md5(i::text)::uuid, 'doc/' || i, body, 'doc-' || i, octet_length(body))
            INTO STRICT staged;
        EXECUTE format('EXECUTE baseline_publish(%L)',staged->>'version_id')
            INTO STRICT published;
        IF published->>'revision' IS DISTINCT FROM '1' THEN
            RAISE EXCEPTION 'publication failed';
        END IF;
    END LOOP;

    -- The cut excerpt belongs only to the second result. Its flag must
    -- disappear when the byte budget removes that result.
    FOREACH budget IN ARRAY ARRAY[800,65536] LOOP
        EXECUTE format('EXECUTE proposed_literal(''hit'',2,4,%L,''hits'')',budget)
            INTO STRICT response;
        RAISE NOTICE 'budget=% truncation=%',budget,response->'truncation';
        IF response#>>'{results,0,path}' IS DISTINCT FROM 'doc/1'
           OR jsonb_array_length(response->'results') IS DISTINCT FROM
               (CASE budget WHEN 800 THEN 1 ELSE 2 END)
           OR (response#>>'{truncation,excerpts_truncated}')::boolean IS DISTINCT FROM
               (budget = 65536) THEN
            RAISE EXCEPTION 'incorrect flags for retained prefix';
        END IF;
        EXECUTE format('EXECUTE baseline_resolve(%L)',response#>>'{results,0,evidence_id}')
            INTO STRICT citation;
        IF citation->>'verified' IS DISTINCT FROM 'true' OR citation->>'text' IS DISTINCT FROM 'hit'
           THEN RAISE EXCEPTION 'unverified plain SQL citation'; END IF;
    END LOOP;
END $$;
ROLLBACK;
\echo STANDALONE_OK
