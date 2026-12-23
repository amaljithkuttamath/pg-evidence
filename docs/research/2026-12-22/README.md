# When equal byte limits return different citations

December 22, 2026 (UTC) · [Raw database output](run.json) · [Host checks and input hashes](host.json)

At **3,322 bytes**, the SQL control returned nine citations even though its
ten-citation response measured exactly 3,322 bytes. The extension returned all
ten. For a single requested result the direction reversed at 575 bytes. The
reader saw the same ordered result objects in both arms at 65,536 bytes.

| Requested | Byte limit | Extension rows (bytes) | SQL rows (bytes) |
| ---: | ---: | ---: | ---: |
| 1 | 255 | SQLSTATE 54000 | NULL |
| 1 | 256 | SQLSTATE 54000 | 0 (129) |
| 1 | 575 | 0 (408) | 1 (448) |
| 1 | 697 | 1 (697) | 1 (448) |
| 10 | 3,312 | 9 (3,020) | 9 (3,000) |
| 10 | 3,313 | 10 (3,313) | 9 (3,000) |
| 10 | 3,322 | 10 (3,313) | 9 (3,000) |
| 10 | 3,446 | 10 (3,313) | 10 (3,322) |

The [SQL wrapper](../../../baseline/wrapper.sql) reserves 256 bytes and
charges a separator for every item. Its shorter envelope omits fields such as
node statistics and readiness, while spaces in each item accumulate with row
count. The [extension](../../../src/render.rs) fits the complete compact
response. A single constant adjustment cannot match both boundaries here.

**Before timing**, require the independent SQL control to emit the same
fields, escaping, separators, truncation flags and envelope error as the
extension. Check exact text lengths before JSON normalization and compare
ordered citation IDs at the full size and one byte either side. Keep the SQL
implementation independent. A change to the benchmark control needs separate
review. No candidate or holdout ran. These two literal queries establish
neither a token advantage nor a general crossover point.

## Reproduction

From the repository root, as an administrator in a **new disposable UTF-8
database** with pg_evidence installed on the server, run the following in
one session. The setup and wrapper commit objects including two cluster roles.
Use a disposable cluster and discard it after the check.

```sh
psql -X -v ON_ERROR_STOP=1 \
  -f docs/research/2026-12-22/setup.sql \
  -f baseline/wrapper.sql \
  -f docs/research/2026-12-22/check.sql
```

[Setup](setup.sql) publishes ten single-span paths with the same quoted,
accented text, CRLF and a four-byte emoji. Both arms use the same tables,
IDs and snapshot. The 12-byte excerpt ends inside the emoji, leaving a
10-byte prefix. [Assertions](check.sql) require SQLSTATE 42501 on both
search and resolution for the excluded role. A reader verifies the full
sources, result order, excerpt cuts, budget drops and retained prefixes.
The script checks the observed mismatch and should be revisited when the
control changes. It is separate from the frozen evaluator.

Both Docker runs used the cached [PR #3 image](https://github.com/amaljithkuttamath/pg-evidence/commit/679f2e7cd851692c164934f8e4920858b07df9cb)
on Linux ARM64, PostgreSQL 18.6 and pg_evidence 0.1.0. The second run adds
the SQL response's exact measured size to each set of limits. The database
was isolated from the network. Neither run exercised an ANN index or a new
build of main. Benchmark and control file hashes match December 14.

## Implications for comparisons

- [Grep and vector tool study, May 14](https://arxiv.org/abs/2605.15184v1)
  varies inline versus file access and agent harness. Keep the delivery mode
  fixed when comparing storage arms. Count follow-up reads when measuring
  model consumption. Database bytes alone cannot answer that question.
- [Claim verification benchmark, December 9](https://arxiv.org/abs/2612.14537v1)
  reports mixed results from increasing retrieval depth and leaves oracle
  evidence experiments open. Record separately whether a supporting span was
  found, survived rendering, resolved to its source and supported the answer.
  The local probe covers byte integrity and retention only.
- [pg_search 0.28.2, December 17](https://github.com/paradedb/paradedb/releases/tag/v0.28.2)
  [backported](https://github.com/paradedb/paradedb/pull/8047) a
  [join score fix](https://github.com/paradedb/paradedb/pull/8045). A rounding
  difference changed the winning row at LIMIT 1. For ranked text, compare IDs
  and scores under pushed and unpushed filters before attributing missing
  citations to rendering. [0.28.3, December 20](https://github.com/paradedb/paradedb/releases/tag/v0.28.3)
  adds [vector sort warnings](https://github.com/paradedb/paradedb/pull/8015).
  Save warnings alongside plans in any separately approved vector comparison.
- [pgvector's December 22 fix](https://github.com/pgvector/pgvector/commit/3dd6cafb27d7759f9090028762c188068dcfc028)
  is listed under unreleased 1.0.1. The [standby report](https://github.com/pgvector/pgvector/issues/1104)
  used PostgreSQL 16.16, pgvector 1.0.0 and instrumented L2 search during
  primary vacuum. For future replica tests, record replay position and scan
  errors separately from underfilled results. Applicability to the PG18
  cosine workload remains unverified.
- The December 22 release check still showed
  [PostgreSQL 18.7](https://www.postgresql.org/support/versioning/),
  [pgrx 0.20.1](https://github.com/pgcentralfoundation/pgrx/releases/tag/v0.20.1)
  and [pgvectorscale 0.9.1](https://github.com/timescale/pgvectorscale/releases/tag/0.9.1).
  The [patched rebuild](../2026-11-30.md) remains open. None of the upstream
  fixes above was tested locally.
