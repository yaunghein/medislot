# D5. ADR-1: PostgreSQL alone. No Redis cache, no DuckDB analytics store, no document database

The numbers are in `01_numbers_and_overview.md`.

## Context

Do we need a second data store? The numbers are small: 0.06 writes and 0.2 reads each second at the peak, and less than 2 GB after 5 years. One PostgreSQL server can usually do thousands of simple writes each second. The two rules that must never break (no double booking, no wrong note access) are in PostgreSQL constraints and RLS. A copy of the data in a second store is outside these rules.

## Options considered

| Option | Pros | Cons |
|---|---|---|
| **1. PostgreSQL only** | One system to secure, back up and monitor. The `EXCLUDE` constraint and RLS protect all data. D3: all 8 queries take ≤ 150 ms on the seed with 182,147 appointments | The reports share the server with the bookings |
| 2. + Redis cache for free slots | Lookups in less than 1 ms | Not necessary: Q1 already takes ~1 ms (~13 ms for the first call in a new session), and we need 0.2 calls each second. Old cache data shows a booked slot as free. The cache needs invalidation on each booking and cancellation |
| 3. + DuckDB for the reports (nightly copy) | Fast scans of many rows (S09 lab: DuckDB scans 3 million orders in a Parquet file) | We have ~115,000 rows each year. Q5 takes ~140 ms in PostgreSQL on 18 months of data. A nightly job to operate. A copy of patient data outside RLS |
| 4. + Document store (MongoDB) or `JSONB` for the notes | Flexible structure | The notes are free text. A `TEXT` column is sufficient. RLS on a second database is a second security system |

## Decision

**Option 1: PostgreSQL alone.** The main reason: the critical rules are inside PostgreSQL. Also, the measured times are much less than the targets (200 ms for Q1 and Q2, 5 s for reports). A second store adds risk and work, but it does not solve a problem that we have.

## Consequences

- **Easier:** one system to secure, one backup, one place for the rules. The application cannot get an old free slot from a cache.
- **Harder:** the reports run on the same server as the bookings. The indexes of D3 must stay correct when the queries change.
- **Operate and monitor:** `pg_stat_statements` for slow queries. The time of Q1 and of the booking `INSERT` at the peak (Monday 08:00).
- **Revisit when:**
  - the reports make the bookings slower (booking > 500 ms at the peak). Then add a read replica, or a nightly DuckDB copy without patient names;
  - the free-slot lookups reach ~1,000 each second (for example, a public booking website): add a cache;
  - the clinics need a full-text search in the notes: first try a PostgreSQL full-text index (`tsvector`).
