-- Disposable database only. The baseline wrapper commits its own transaction.
\set ON_ERROR_STOP on
\set corpus probe
SET statement_timeout = '10s';
CREATE EXTENSION pg_evidence;
SELECT version(), current_setting('server_encoding') AS encoding;
SELECT extname, extversion FROM pg_extension ORDER BY extname;
SELECT evidence.init_collection('probe', '{}');
DO $$
DECLARE
    body constant text := E'hit "é"\r\n😀';
    staged jsonb;
BEGIN
    FOR i IN 1..10 LOOP
        staged := evidence.stage_version('probe', jsonb_build_object(
            'asset_id', md5(i::text)::uuid, 'expected_revision', 0,
            'path', 'doc/' || lpad(i::text, 2, '0'), 'ingestion_key', i::text,
            'source', body, 'source_sha256', encode(sha256(convert_to(body,'UTF8')), 'hex'),
            'spans', jsonb_build_array(jsonb_build_object(
                'start_byte', 0, 'end_byte', octet_length(body)))))::jsonb;
        PERFORM evidence.publish_version('probe', jsonb_build_object(
            'version_id', staged->>'version_id'));
    END LOOP;
END $$;
CREATE ROLE probe_reader NOLOGIN;
CREATE ROLE probe_denied NOLOGIN;
GRANT USAGE ON SCHEMA evidence TO probe_reader, probe_denied;
GRANT USAGE ON SCHEMA probe TO probe_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA probe TO probe_reader;
SET ROLE probe_reader;
