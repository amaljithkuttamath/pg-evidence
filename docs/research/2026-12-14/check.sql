-- One disposable, empty database, psql with an administrator. No timing.
\set ON_ERROR_STOP on
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL statement_timeout = '10s';
CREATE EXTENSION vector;
CREATE EXTENSION pg_evidence;
SELECT version(), current_setting('server_encoding') AS encoding;
SELECT extname, extversion FROM pg_extension ORDER BY extname;
SELECT evidence.init_collection('probe', '{"embedding_model":"tiny","embedding_dimensions":2}');

-- Revision 0 of a is superseded. Both excluded current rows would beat a.
DO $$
DECLARE
    doc record;
    staged jsonb;
    asset uuid;
BEGIN
    FOR doc IN SELECT * FROM (VALUES
        ('a', 0, 'guide/a', 'old café', '[1,0]', '["red","blue"]'),
        ('a', 1, 'guide/a', 'new café', '[2,1]', NULL),
        ('b', 0, 'guide/b', 'left', '[1,1]', '["red"]'),
        ('c', 0, 'guide/c', 'right', '[1,-1]', '["blue"]'),
        ('d', 0, 'guide/d', 'wrong tag', '[1,0]', '["green"]'),
        ('e', 0, 'xguide/e', 'wrong prefix', '[1,0]', '["red"]')
    ) AS rows(key, rev, path, body, vec, tags) LOOP
        asset := md5(doc.key)::uuid;
        staged := evidence.stage_version('probe', jsonb_build_object(
            'asset_id', asset, 'expected_revision', doc.rev, 'path', doc.path,
            'ingestion_key', doc.key || doc.rev, 'source', doc.body,
            'source_sha256', encode(sha256(convert_to(doc.body,'UTF8')), 'hex'),
            'spans', jsonb_build_array(jsonb_build_object(
                'start_byte', 0, 'end_byte', octet_length(doc.body)))))::jsonb;
        PERFORM evidence.attach_embeddings('probe', jsonb_build_object(
            'version_id', staged->>'version_id', 'model', 'tiny',
            'embeddings', jsonb_build_array(jsonb_build_object(
                'evidence_id', staged#>>'{spans,0,evidence_id}', 'vector', doc.vec::jsonb))));
        PERFORM evidence.publish_version('probe', jsonb_build_object(
            'version_id', staged->>'version_id'));
        IF doc.tags IS NOT NULL THEN
            PERFORM evidence.annotate('probe', jsonb_build_object(
                'action','tag', 'asset_id',asset, 'expected_annotation_revision',0,
                'tags',doc.tags::jsonb));
        END IF;
    END LOOP;
END $$;

CREATE ROLE probe_reader NOLOGIN;
CREATE ROLE probe_denied NOLOGIN;
GRANT USAGE ON SCHEMA evidence TO probe_reader, probe_denied;
GRANT USAGE ON SCHEMA probe TO probe_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA probe TO probe_reader;
SET LOCAL ROLE probe_reader;
SELECT current_user, current_setting('hnsw.iterative_scan') AS iterative_scan,
       current_setting('hnsw.ef_search') AS ef_search,
       current_setting('hnsw.max_scan_tuples') AS max_scan_tuples,
       current_setting('hnsw.scan_mem_multiplier') AS scan_mem_multiplier,
       current_setting('work_mem') AS work_mem;

-- Compute all distances only after materializing reader-visible current spans.
-- No vector ORDER BY or LIMIT in the base scan. EXISTS preserves one row per ID.
CREATE TEMP VIEW exact_hits AS
WITH eligible AS MATERIALIZED (
    SELECT s.evidence_id, s.version_id, v.path, s.text, e.embedding
    FROM probe.assets a
    JOIN probe.versions v ON v.version_id = a.current_version_id
    JOIN probe.spans s USING (version_id)
    JOIN probe.embeddings e USING (evidence_id)
    WHERE starts_with(v.path, 'guide/')
      AND EXISTS (SELECT FROM probe.tags t
                  WHERE t.asset_id = a.asset_id AND t.tag IN ('red','blue'))
)
SELECT evidence_id, version_id, path, text,
       embedding OPERATOR(public.<=>) '[1,0]'::public.vector AS distance
FROM eligible;
SELECT path, text, distance FROM exact_hits ORDER BY distance, path;
SELECT evidence_id AS old_id FROM probe.spans WHERE text = 'old café' \gset
SELECT set_config('probe.old_id', :'old_id', true) IS NOT NULL AS saved_id;

DO $$
DECLARE
    k integer;
    response jsonb;
    hit jsonb;
    citation jsonb;
    expected record;
    seen uuid[];
    cutoff float8;
    old_citation jsonb;
BEGIN
    IF (SELECT array_agg(path ORDER BY path) FROM exact_hits)
        IS DISTINCT FROM ARRAY['guide/a','guide/b','guide/c']
        OR (SELECT count(DISTINCT distance) FROM exact_hits) <> 2 THEN
        RAISE EXCEPTION 'unexpected oracle membership or tie';
    END IF;
    FOREACH k IN ARRAY ARRAY[2,5] LOOP
        response := evidence.query('probe', jsonb_build_object(
            'nodes', jsonb_build_array(jsonb_build_object(
                'id','q', 'op','semantic', 'model','tiny', 'vector',jsonb_build_array(1,0),
                'filter','{"path_prefix":"guide/","tags_any":["red","blue"]}'::jsonb,
                'limit', k)), 'output','q'))::jsonb;
        RAISE NOTICE 'k=% response=%', k, response;
        IF jsonb_array_length(response->'results') IS DISTINCT FROM least(k,3)
           OR (response#>>'{truncation,underfilled}')::boolean IS DISTINCT FROM (k > 3)
           OR (response->>'approximate')::boolean IS DISTINCT FROM true
           OR (response->>'complete')::boolean IS DISTINCT FROM false THEN
            RAISE EXCEPTION 'unexpected count or flags';
        END IF;
        SELECT max(distance) INTO cutoff FROM
            (SELECT distance FROM exact_hits ORDER BY distance LIMIT k) nearest;
        seen := ARRAY[]::uuid[];
        FOR hit IN SELECT value FROM jsonb_array_elements(response->'results') LOOP
            SELECT * INTO STRICT expected FROM exact_hits
                WHERE evidence_id = (hit->>'evidence_id')::uuid;
            IF expected.evidence_id = ANY(seen) OR expected.distance > cutoff
               OR expected.version_id IS DISTINCT FROM (hit->>'version_id')::uuid
               OR expected.path IS DISTINCT FROM hit->>'path' THEN
                RAISE EXCEPTION 'duplicate, non-nearest or mismatched citation';
            END IF;
            seen := array_append(seen, expected.evidence_id);
            citation := evidence.resolve('probe', expected.evidence_id)::jsonb;
            IF citation->>'status' IS DISTINCT FROM 'current'
               OR citation->>'verified' IS DISTINCT FROM 'true'
               OR convert_to(citation->>'text','UTF8') IS DISTINCT FROM convert_to(expected.text,'UTF8') THEN
                RAISE EXCEPTION 'current citation failed verification';
            END IF;
        END LOOP;
        IF EXISTS (SELECT FROM exact_hits WHERE distance < cutoff AND evidence_id <> ALL(seen)) THEN
            RAISE EXCEPTION 'missing strictly closer result';
        END IF;
    END LOOP;
    old_citation := evidence.resolve('probe', current_setting('probe.old_id')::uuid)::jsonb;
    IF old_citation->>'status' IS DISTINCT FROM 'historical'
       OR old_citation->>'verified' IS DISTINCT FROM 'true'
       OR convert_to(old_citation->>'text','UTF8') IS DISTINCT FROM convert_to('old café','UTF8') THEN
        RAISE EXCEPTION 'historical citation failed verification';
    END IF;
END $$;

RESET ROLE;
SET LOCAL ROLE probe_denied;
DO $$
BEGIN
    BEGIN
        PERFORM evidence.resolve('probe', current_setting('probe.old_id')::uuid);
        RAISE EXCEPTION 'unauthorized resolution succeeded';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'resolve denied as expected (%)', SQLSTATE;
    END;
    BEGIN
        PERFORM evidence.query('probe', '{"nodes":[{"id":"q","op":"semantic","model":"tiny","vector":[1,0]}],"output":"q"}');
        RAISE EXCEPTION 'unauthorized search succeeded';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'query denied as expected (%)', SQLSTATE;
    END;
END $$;
ROLLBACK;
\echo FILTERED_CORRECTNESS_OK
