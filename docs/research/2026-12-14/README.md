# Filtered vector correctness on December 14, 2026

A restricted reader retrieved the three eligible spans when asking for five.
Asking for two returned the closest span and one of two tied neighbors. The
[raw output](run.json) records the IDs, distances, flags and settings. The run
used the existing Linux ARM64 **[PR #3 build](https://github.com/amaljithkuttamath/pg-evidence/commit/679f2e7cd851692c164934f8e4920858b07df9cb)**
with PostgreSQL 18.6 and pgvector 0.8.7. Main remains at
[f3a2ce8](https://github.com/amaljithkuttamath/pg-evidence/commit/f3a2ce82ce93f901458d7ac10fe4a582a82fcc2f).
The [patched rebuild](../2026-11-30.md) remains outstanding.

## Reproduce the check

Run `psql -X -v ON_ERROR_STOP=1 -f check.sql` as an administrator in an empty,
disposable UTF-8 database with both extensions available and the default public
schema. [The script](check.sql) creates the roles and data inside one repeatable
read transaction and rolls it back. The recorded Docker command uses the local
image ID and no network. Generated citation IDs vary between runs.

- Of six embeddings, three closer ones must be excluded by version, tag or path.
  One eligible asset has both matching tags and must appear only once.
- Independent SQL materializes eligible rows under the reader role before
  computing cosine distance. Every returned ID must qualify, every strictly
  closer row must be present, and a tie can fill only the remaining slots.
- The reader resolved current citations and the superseded `old café` span to
  verified UTF-8 bytes. A second role lacking corpus access received SQLSTATE
  `42501` on both search and historical resolution.

The small example checks set membership and permissions. It does not establish
which access path PostgreSQL chose, measure ANN recall at scale, exercise RLS
policies or match serialized response budgets. No optimization or holdout ran.
[Host results](host.json) include checksums of the unchanged benchmark inputs.

## Why isolate the exact reference

On December 8, [pgvector 1.0.0](https://github.com/pgvector/pgvector/blob/5ffa949c3f286ec8fe3b37ec4c17dd24d2522afc/CHANGELOG.md)
shipped the [previously observed defaults](../2026-12-07.md), including iterative
HNSW scans. The local session still reported `off`. The new version also changes
portable compilation defaults. Record build flags when comparing versions.

[ParadeDB 0.28.0](https://github.com/paradedb/paradedb/releases/tag/v0.28.0)
shipped the same day. It can [index existing pgvector columns](https://github.com/paradedb/paradedb/pull/7648)
and [plan supported single-table vector top-k queries without a search predicate](https://github.com/paradedb/paradedb/pull/7784).
A plain distance-ordered query alone therefore cannot certify an exact reference.
Keep eligibility separate from ranking, inspect the actual plan and record
[filter strategy, segment types and stopping reasons](https://github.com/paradedb/paradedb/pull/7694)
outside timed samples. The single-table change does not establish support for
our multi-table query. The frozen protocol assigns pg_search to ranked text.
A vector comparison would need separate review. Neither new release was installed.

[SURF v1, November 27](https://arxiv.org/html/2611.36963v1), studies substring
eligibility in approximate vector search. The distinction matters here.
`xguide/e` contains `guide/` but fails the API's path-prefix test. A substring
index would need a prefix recheck before ranking to preserve this contract.
No paper results were reproduced.

The December 14 release check still found [PostgreSQL 18.7](https://www.postgresql.org/support/versioning/),
[pgrx 0.20.1](https://github.com/pgcentralfoundation/pgrx/releases/tag/v0.20.1)
and [pgvectorscale 0.9.1](https://github.com/timescale/pgvectorscale/releases/tag/0.9.1).
