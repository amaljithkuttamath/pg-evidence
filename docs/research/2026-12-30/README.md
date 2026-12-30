# Matching literal citations at the response boundary

Scheduled December 29, executed December 30, 2026 UTC.
[Database logs](run.json) · [Host checks and hashes](host.json)

The [proposed SQL statement](../../../baseline/proposals/literal.sql) returned
the same bytes as the extension in **310 responses**. Another 72 calls agreed
on SQLSTATE 54000 and the reason for rejecting an oversized envelope. These
are 191 input combinations repeated under two plan modes. The current
benchmark still uses its original SQL.

| Requested | Limit in bytes | Original SQL rows | Proposed SQL rows | Extension rows |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 575 | 1 | 0 | 0 |
| 1 | 697 | 1 | 1 | 1 |
| 10 | 3,313 | 9 | 10 | 10 |
| 10 | 3,322 | 9 | 10 | 10 |

The [December 22 diagnostic](../2026-12-22/README.md) reproduced the mismatch
first. SQL reserved 256 bytes for metadata regardless of how many results
survived. The proposal escapes each scalar, counts the UTF-8 bytes of items
and separators, and recalculates metadata as it drops whole items from the
end. Node counts describe retrieval. The outer counts describe delivery.
Only a retained excerpt can set the excerpt truncation flag.

## What passed

- The [paired check](check.sql) uses the existing ten documents, the same
  snapshot and the same generated IDs. Both forced generic and forced custom
  plans yielded 155 byte matches each, including 75 responses with budget
  drops per mode. Cases include zero hits, fewer hits than requested,
  CRLF, quotes, and cuts inside two- and four-byte characters.
- A reader resolved all ten distinct citations in each mode. After the reader
  populated a generic plan, an excluded role received 42501. The previous
  check also verified denial of search and resolution in both original arms.
- The [independent check](standalone.sql) used a second database with only
  PL/pgSQL installed. SQL staged and published two documents, then resolved
  a citation. At 800 bytes, removing the only shortened excerpt cleared
  `excerpts_truncated` while preserving `dropped_for_budget = 1`.

## Reproduce

Run from the repository root as an administrator. Use **two disposable
clusters** with empty UTF-8 databases. Setup commits roles and schema objects.
The paired cluster needs the extension files available. The exact offline
Docker commands and the initial Docker startup failure are in [run.json](run.json).

```sh
psql "$PAIRED_DB" -X -v ON_ERROR_STOP=1 \
  -f docs/research/2026-12-22/setup.sql -f baseline/wrapper.sql \
  -f docs/research/2026-12-22/check.sql -f baseline/proposals/literal.sql \
  -f docs/research/2026-12-30/check.sql

psql "$PLAIN_DB" -X -v ON_ERROR_STOP=1 -v corpus=plain \
  -f baseline/schema.sql -f baseline/wrapper.sql \
  -f baseline/proposals/literal.sql -f docs/research/2026-12-30/standalone.sql
```

Both runs used the cached [PR #3 build](https://github.com/amaljithkuttamath/pg-evidence/commit/679f2e7cd851692c164934f8e4920858b07df9cb)
on ARM64 Linux with PostgreSQL 18.6. The paired database loaded pg_evidence
0.1.0. This was not a fresh build of main. The benchmark protocol, seeds,
thresholds, smoke files and existing control were unchanged. No optimization
candidate or holdout ran.

## Scope of review

The proposed statement accepts validated inputs for one unfiltered literal
node on a text-only collection. It requires a session with temporary object
privileges. It assumes the same configured limits and timeout. Error message
wording, request validation, vector readiness, other operators, and independent
corpus ID mapping remain outside this check. The smoke runner compares result
projections. Adopting the new statement for timing needs separate review,
including matching both complete envelopes and measuring on controlled hardware.
These results support no speed, memory or token claim.

## Research implications

- [Recall Is Not Enough, August 5 revision](https://arxiv.org/abs/2607.00725v2)
  measures whether answers survive context packing. Preserve both the ranked
  candidate IDs and the delivered IDs in a future agent evaluation. Equal
  counts alone cannot show whether the supporting passage survived.
  [PAGORAG, December 5](https://arxiv.org/abs/2612.08561v1) connects evidence
  spans to policy-valid graph paths. For a future neighbor control, check
  both endpoint access and whether each rendered edge still has its returned
  endpoint. Neither paper establishes answer quality for this SQL fixture.
- [pg_search 0.28.5, December 29](https://github.com/paradedb/paradedb/releases/tag/v0.28.5)
  includes a [change to reader and vacuum scheduling](https://github.com/paradedb/paradedb/pull/8164)
  and [memory error hints](https://github.com/paradedb/paradedb/pull/8188).
  Test a new reader while an old cursor holds up vacuum. Preserve memory
  errors under the declared settings. Following a hint to increase work_mem
  mid-run would invalidate a fixed-memory comparison.
- [pgvector's December 26 change](https://github.com/pgvector/pgvector/pull/1108)
  addresses inconsistent target selection in native code and LLVM bitcode
  on musl. Record libc and JIT configuration for Alpine comparisons.
  The [pinned changelog](https://github.com/pgvector/pgvector/blob/e0ad4e01eb0177d3f2506463f80a28d244bf8779/CHANGELOG.md)
  still lists 1.0.1 as unreleased. Neither Docker run tested this change.
- The December 30 check found [PostgreSQL 18.7](https://www.postgresql.org/support/versioning/),
  [pgrx 0.20.1](https://github.com/pgcentralfoundation/pgrx/releases/tag/v0.20.1)
  and [pgvectorscale 0.9.1](https://github.com/timescale/pgvectorscale/releases/tag/0.9.1).
  The [patched rebuild](../2026-11-30.md) remains outstanding.
