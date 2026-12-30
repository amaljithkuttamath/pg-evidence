-- Run after the December 22 setup and checks, then the proposed control.
\set ON_ERROR_STOP on
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL ROLE probe_reader;

-- Start as a reader so the denied role also tests reuse of a cached plan.
SET LOCAL plan_cache_mode = force_generic_plan;
EXECUTE proposed_literal('hit', 1, 12, 697, 'q');
SET LOCAL ROLE probe_denied;
DO $$
BEGIN
    EXECUTE 'EXECUTE proposed_literal(''hit'',1,12,697,''q'')';
    RAISE EXCEPTION 'cached SQL search exposed the corpus';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'proposed SQL search denied (%)', SQLSTATE;
END $$;

SET LOCAL ROLE probe_reader;
DO $$
DECLARE
    mode text;
    c record;
    req jsonb;
    budget int;
    expected text;
    actual text;
    detail text;
    full_bytes int;
    successes int;
    errors int;
    cutoffs int;
    hit jsonb;
    citation jsonb;
    seen uuid[];
BEGIN
    FOREACH mode IN ARRAY ARRAY['force_generic_plan','force_custom_plan'] LOOP
        PERFORM set_config('plan_cache_mode',mode,true);
        seen := '{}';
        successes := 0;
        errors := 0;
        cutoffs := 0;
        FOR c IN SELECT * FROM (VALUES
            ('hit',1,12,'q'), ('hit',10,12,'q'), ('hit',11,14,'hits'),
            ('absent',1,12,'q'), ('hit',2,0,'no_excerpt'),
            ('é',3,6,'accent'), ('😀',10,13,'emoji'), ('hit',10,14,'complete')
        ) AS cases(needle,k,excerpt,node) LOOP
            req := jsonb_build_object('nodes',jsonb_build_array(jsonb_build_object(
                'id',c.node,'op','literal','text',c.needle,'limit',c.k)),
                'output',c.node,'excerpt_bytes',c.excerpt);
            full_bytes := octet_length(evidence.query('probe',req)::text);
            FOR budget IN SELECT DISTINCT b FROM unnest(ARRAY[
                255,256,407,408,409,448,574,575,576,696,697,698,1024,2048,
                3312,3313,3314,3322,3445,3446,3447,65536,
                full_bytes-1,full_bytes,full_bytes+1]) b ORDER BY b LOOP
                BEGIN
                    expected := evidence.query('probe',req ||
                        jsonb_build_object('max_response_bytes',budget))::text;
                EXCEPTION WHEN SQLSTATE '54000' THEN
                    GET STACKED DIAGNOSTICS detail = PG_EXCEPTION_DETAIL;
                    IF detail::jsonb->>'reason' IS DISTINCT FROM 'response_envelope_too_large'
                        THEN RAISE; END IF;
                    expected := NULL;
                END;
                BEGIN
                    EXECUTE format('EXECUTE proposed_literal(%L,%L,%L,%L,%L)',
                        c.needle,c.k,c.excerpt,budget,c.node) INTO STRICT actual;
                    IF actual IS NULL THEN RAISE EXCEPTION 'unexpected SQL NULL'; END IF;
                EXCEPTION WHEN SQLSTATE '54000' THEN
                    GET STACKED DIAGNOSTICS detail = PG_EXCEPTION_DETAIL;
                    IF detail::jsonb->>'reason' IS DISTINCT FROM 'response_envelope_too_large'
                       OR (detail::jsonb->>'max')::int IS DISTINCT FROM budget THEN RAISE; END IF;
                    actual := NULL;
                END;
                IF convert_to(actual,'UTF8') IS DISTINCT FROM convert_to(expected,'UTF8')
                   OR octet_length(actual) > budget THEN
                    RAISE EXCEPTION 'mismatch for %, limit %, % bytes: SQL %, extension %',
                        c.node,c.k,budget,actual,expected;
                END IF;
                IF actual IS NULL THEN
                    errors := errors + 1;
                    CONTINUE;
                END IF;
                successes := successes + 1;
                IF (actual::jsonb#>>'{truncation,dropped_for_budget}')::int > 0 THEN
                    cutoffs := cutoffs + 1;
                END IF;
                IF c.node = 'q' AND c.needle = 'hit' AND budget IN (575,697,3313,3322) THEN
                    RAISE NOTICE '% k=% budget=% rows=% bytes=%',mode,c.k,budget,
                        actual::jsonb#>>'{truncation,returned}',octet_length(actual);
                END IF;
                FOR hit IN SELECT value FROM jsonb_array_elements(actual::jsonb->'results') LOOP
                    IF (hit->>'evidence_id')::uuid = ANY(seen) THEN CONTINUE; END IF;
                    citation := evidence.resolve('probe',(hit->>'evidence_id')::uuid)::jsonb;
                    IF citation->>'verified' IS DISTINCT FROM 'true'
                       OR citation->>'text' IS DISTINCT FROM E'hit "é"\r\n😀'
                       OR citation->>'version_id' IS DISTINCT FROM hit->>'version_id' THEN
                        RAISE EXCEPTION 'citation mismatch';
                    END IF;
                    seen := array_append(seen,(hit->>'evidence_id')::uuid);
                END LOOP;
            END LOOP;
        END LOOP;
        IF cardinality(seen) <> 10 OR errors = 0 OR cutoffs = 0 THEN
            RAISE EXCEPTION 'missing coverage';
        END IF;
        RAISE NOTICE '% identical responses=% (budget drops=%), matched errors=%, distinct citations=%',
            mode,successes,cutoffs,errors,cardinality(seen);
    END LOOP;
END $$;
ROLLBACK;
\echo LITERAL_PARITY_OK
