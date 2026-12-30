-- Opt-in control for one unfiltered literal node on a text-only collection.
-- Assumes validated requests within collection limits. No extension calls.
-- Session-local, with the same statement_timeout as the extension arm.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path = pg_catalog, pg_temp;

-- Count UTF-8 bytes of the retained prefix, including separators. Only the
-- suffix changes with the result count. Join the winning prefix once.
CREATE FUNCTION pg_temp.literal_response(items text[], first_cut int, more boolean,
                                        requested int, budget int, node text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    total int := cardinality(items);
    kept int := total;
    head constant text := '{"results":[';
    tail text;
    bytes bigint;
    cut boolean;
    truncated boolean;
    stats text := format(
        '"nodes":[{"id":%s,"op":"literal","requested":%s,"returned":%s,"truncated":%s,"underfilled":%s}],',
        to_json(node), requested, total, more::text, (total < requested)::text);
BEGIN
    SELECT coalesce(sum(octet_length(item)),0) + greatest(total-1,0) INTO bytes
        FROM unnest(items) AS t(item);
    LOOP
        cut := coalesce(first_cut <= kept,false);
        truncated := more OR kept < total;
        tail := format(
            '],"edges":[],"truncation":{"requested":%s,"returned":%s,"truncated":%s,'
            '"underfilled":%s,"dropped_for_budget":%s,"edges_truncated":false,'
            '"excerpts_truncated":%s},%s'
            '"readiness":{"literal":"ready","regex":"ready","lexical":"ready","semantic":"not_configured"},'
            '"approximate":false,"complete":%s}',
            requested, kept, truncated::text, (kept < requested)::text,
            total-kept, cut::text, stats, (NOT truncated AND NOT cut)::text);
        IF octet_length(head) + bytes + octet_length(tail) <= budget THEN
            RETURN head || array_to_string(items[1:kept],',') || tail;
        END IF;
        IF kept = 0 THEN
            RAISE EXCEPTION 'response envelope exceeds byte budget'
                USING ERRCODE = '54000', DETAIL = json_build_object(
                    'reason','response_envelope_too_large','max',budget)::text;
        END IF;
        bytes := bytes - octet_length(items[kept]) - (kept > 1)::int;
        kept := kept - 1;
    END LOOP;
END $$;

-- Parameters are literal text, k, excerpt bytes, response bytes and node ID.
PREPARE proposed_literal(text, int, int, int, text) AS
WITH hits AS MATERIALIZED (
    SELECT s.evidence_id, s.version_id, v.asset_id, v.path, s.start_byte, s.end_byte,
           row_number() OVER (ORDER BY v.path, s.start_byte, s.evidence_id) AS rn
    FROM :"corpus".spans s
    JOIN :"corpus".assets a ON a.current_version_id = s.version_id
    JOIN :"corpus".versions v ON v.version_id = s.version_id
    WHERE strpos(s.text,$1) > 0
    ORDER BY v.path, s.start_byte, s.evidence_id
    LIMIT $2 + 1
), excerpts AS (
    SELECT h.*, ex.excerpt, octet_length(ex.excerpt) < h.end_byte-h.start_byte AS cut
    FROM hits h JOIN :"corpus".spans s USING (evidence_id)
    -- Back up at most three bytes to a UTF-8 boundary.
    CROSS JOIN LATERAL (
        SELECT convert_from(substring(raw FROM 1 FOR n-backoff),'UTF8') AS excerpt
        FROM (SELECT convert_to(left(s.text,$3),'UTF8') AS raw) bytes
        CROSS JOIN LATERAL (SELECT least($3,octet_length(raw)) AS n) cap
        CROSS JOIN generate_series(0,3) AS backoff
        WHERE CASE WHEN n < backoff THEN false
                   WHEN n-backoff = octet_length(raw) THEN true
                   ELSE (get_byte(raw,n-backoff) & 192) <> 128 END
        ORDER BY backoff LIMIT 1
    ) ex
    WHERE h.rn <= $2
), rendered AS (
    SELECT rn, cut, format(
        '{"evidence_id":%s,"version_id":%s,"asset_id":%s,"path":%s,'
        '"start_byte":%s,"end_byte":%s,"status":"current","mode":"literal",'
        '"excerpt":%s,"excerpt_truncated":%s}',
        to_json(evidence_id), to_json(version_id), to_json(asset_id), to_json(path),
        start_byte, end_byte, to_json(excerpt), cut::text) AS item
    FROM excerpts
)
SELECT pg_temp.literal_response(
    coalesce(array_agg(item ORDER BY rn),'{}'::text[]),
    (min(rn) FILTER (WHERE cut))::int,
    EXISTS (SELECT FROM hits WHERE rn > $2), $2, $4, $5)
FROM rendered;
COMMIT;
