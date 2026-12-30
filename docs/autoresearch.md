# Autoresearch

Two tracks support the project:

1. **Upstream research:** follow relevant papers and PostgreSQL, pgrx, pgvector,
   pg_search and pgvectorscale changes. Record primary sources, dates, what was
   learned and a specific implementation or benchmark implication.
2. **Benchmark experiments:** run bounded candidate changes against an unchanged
   evaluator and baseline. Preserve failures and propose useful changes through
   reviewed pull requests.

The experiment pattern is inspired by [autoresearch](https://github.com/karpathy/autoresearch):
keep evaluation fixed while changing a limited implementation surface. Its language
model training workload is not a database benchmark.

## Rules

- Start from a recorded commit, dataset manifest, environment and random seeds.
- Check correctness before comparing performance. A broken citation or permission
  invariant rejects a candidate regardless of speed or token count.
- Keep benchmark thresholds, fixtures and evaluator outside the candidate's edit
  scope. Changes to them require a separate reviewed protocol revision.
- Compare against the matched SQL implementation, not only the previous candidate.
- Use development data for optimization. Do not tune against the final holdout.
- Bound each run by candidate count and wall time; retain timeout and failure records.
- Send improvements as pull requests with the hypothesis, diff, commands, raw
  results and limitations. Do not automatically merge or publish releases.
- Public CI runners can verify builds and correctness. Their timing results are
  exploratory unless the benchmark protocol establishes a suitable controlled host.

## Current availability

The product extension, independent SQL retrieval control, system tests and paired
SQL smoke runner are executable. The control still has documented response-budget
and serialization differences; the smoke fixture is synthetic and timings include
fresh client connections. These do not establish a performance or token advantage.

Before an optimization experiment, verify that its comparison arms match the
specific behavior and budget being measured. The full recall, memory and live-agent
protocol still needs datasets and recorded runs. Vector compression candidates,
including TurboQuant, are tracked in [the experiment plan](vector-compression.md);
none is enabled by default.

The project's coordinator runs the reasoning and opens GitHub proposals; Actions
provides reproducible checks. No model credential is stored in this repository and
no paid model/API evaluation is enabled without a budget decision.

## Research records

- [2026-12-30 literal response parity](research/2026-12-30/README.md)
  — an opt-in SQL control matched raw responses and envelope errors on the December fixture.
- [2026-12-22 response budget boundaries](research/2026-12-22/README.md)
  — equal byte limits can favor either arm even with identical citation IDs.
- [2026-12-14 filtered vector correctness](research/2026-12-14/README.md)
  — runnable role and citation checks, pgvector 1.0 and pg_search 0.28.
- [2026-12-07: search defaults and comparison metadata](research/2026-12-07.md)
  — unreleased pgvector settings changes and the boundary of multi-vector compression research.
- [2026-11-30: patched rebuild and comparator upgrade requirements](research/2026-11-30.md)
  — supersedes the old pgrx pin recommendation; count-aware SSD research limitations.
- [2026-11-09: pgrx migration and joined-search controls](research/2026-11-09.md)
  — four incompatible interrupt calls in the beta migration; permission and multiplicity checks for pg_search.
- [2026-11-02: native comparators and maintenance behavior](research/2026-11-02/README.md)
  — pg_vectorsearch, pg_pinecone and pg_search 0.26.4 reclamation checks.
- [2026-10-26: index layout, cancellation and label-aware compression](research/2026-10-26/README.md)
  — pg_search 0.26.3, LiPQ limitations and per-query recall reporting.
- [2026-10-19: cached filters, adaptive search and dataset readiness](research/2026-10-19/README.md)
  — pg_search 0.26.2, prepared-query checks and MoReVec admission gaps.
- [2026-10-12: upstream fixes and experiment readiness](research/2026-10-12/README.md)
  — pg_search permission/cancellation gates, PostgreSQL-V architecture evidence,
  and the prerequisites still missing for vector optimization experiments.
