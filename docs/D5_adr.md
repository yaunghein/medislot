# D5. Architecture Decision Records: MediSlot

## Numbers (S12 Step 1)

| Number | All 6 clinics | Per clinic |
|---|---|---|
| Rows per day (appointments) | ~400 (~150,000 a year) | ~65 |
| Peak writes per second | ≈ 0.02 (~60 in the busiest hour) | ~10 in that hour |
| Peak reads/s, hottest query | ≈ 0.2 free-slot lookups | ≈ 0.03 |
| Size after one year | 150,000 × 200 B × 2 ≈ 60 MB; all tables < 1 GB | |
| How fresh must reports be? | slots: real time; reports: next day | |
| Down for 10 minutes? | ~10 bookings and ~120 lookups fail | 1–2 bookings on paper |
| Data we can lose (RPO) | ≤ 5 min (≈ 5 bookings) | ≤ 1 booking |
| Time we can be down (RTO) | ≤ 1 hour in clinic hours (~60 bookings on paper) | ~10 on paper |

*Assumptions:* 6 clinics, ~30 doctors, ~20,000 patients; busiest hour ≈ 15% of the day; ~10 lookups per booking; patients in clinic still seen; lost bookings re-entered from confirmation or receipt.

**What is stored where:** everything in **one PostgreSQL database** (ADR-1); backups on separate storage (ADR-2); medical notes in separate tables behind `GRANT` and RLS (ADR-3).

## ADR-1: Data stores: PostgreSQL alone (no Redis cache, no DuckDB analytics store)

### Context
Do we need more than PostgreSQL? One server handles thousands of writes/s (S10); we need ≈ 0.02 writes/s, 0.2 reads/s, < 1 GB a year.

### Options considered
| Option | Pros | Cons |
|---|---|---|
| **1. PostgreSQL only** | One system; constraints and RLS cover everything | Reports share the server |
| 2. + Redis cache for slots | Sub-ms lookups | Not needed at 0.2/s; stale cache shows taken slots free |
| 3. + DuckDB for reports | Fast scans (HW3: 3M rows, ~24 ms) | We have 150,000 rows/year; a nightly job; notes outside RLS |

### Decision
**Option 1.** Both "must never happen" rules are enforced inside PostgreSQL; an extra store would hold copies outside them.

### Consequences
**Easier:** one system to secure. **Harder:** reports need indexes (D3). **Operate:** `pg_stat_statements` for slow queries. **Revisit when** reports slow bookings (replica, DuckDB) or lookups reach thousands/s (cache).

## ADR-2: Backups and recovery: lose at most 5 minutes, back within 1 hour

### Context
How much can we lose (**RPO**), how long can we be down (**RTO**)? A lost day = ~400 bookings we can't rebuild, and freed slots get **double-booked**. We write about once a minute at peak.

### Options considered
| Option | Pros | Cons |
|---|---|---|
| 1. Nightly full copy only | Simplest; < 7 GB | RPO 24 h: ~400 bookings |
| **2. Nightly base backup + WAL every 5 min** | RPO 5 min; restore to any minute today; a few GB | Two jobs to run |
| 3. WAL every second, or a hot standby | RPO ~1 s | 86,400 × 16 MB files a day (≈ 1.4 TB), or a second server, to save ~5 bookings |

### Decision
**Option 2.** Nightly **base backup** (`pg_basebackup`, a physical copy WAL can replay onto; a `pg_dump` can't be), keep **7**; **WAL archived** every 5 min (`archive_timeout`), kept since the last base backup; separate storage. **RTO ≤ 1 hour**: < 1 GB restores in minutes.

### Consequences
**Easier:** a bad `UPDATE` undone to the minute. **Harder:** earlier days restore only to their nightly copy. **Operate:** our team **tests a restore every quarter**; clinics print tomorrow's schedule. **Revisit when** ~15× today's bookings or night booking: a hot standby.

## ADR-3: Medical notes access: separate table + GRANT + RLS + one role per doctor

### Context
Who reads the sensitive notes (the twist)? Treating and head doctors read, the author edits, the patient reads own; reception and analysts never.

### Options considered
| Option | Pros | Cons |
|---|---|---|
| 1. Column on `appointments` | Simplest | Anyone reading appointments reads notes |
| 2. Separate table + `GRANT` | Blocks reception and analysts | Every doctor reads all notes |
| **3. Table + `GRANT` + RLS + role per doctor** | Doctors see only their patients; identity can't be faked | A role per doctor |

### Decision
**Option 3:** only it enforces "treating doctor only" in the database; old versions kept, no `DELETE`.

### Consequences
**Easier:** the rules hold even if the app has a bug. **Harder:** a role per new doctor. **Operate:** nobody works as the owner (it bypasses RLS). **Revisit when** referrals need notes before any booking.
