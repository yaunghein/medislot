# D5. Architecture decision records: MediSlot

Each ADR uses the template of the brief: Context (problem + D1 numbers), Options considered (3, with pros and cons), Decision (choice + main reason), Consequences (easier, harder, operate and monitor, revisit when).

## Numbers (D1, measured in D3 / D4)

| Number | All 6 clinics | Each clinic |
|---|---|---|
| Appointments | ~400 each weekday, ~80 each weekend day, ~115,000 each year | ~65 each weekday |
| Peak writes (busiest hour, Monday morning) | ~60 bookings ≈ 0.02 each second; all writes ≈ 0.06 each second | ~10 bookings in that hour |
| Peak reads (hottest query: free slots) | ~600 in the busiest hour ≈ 0.2 each second | ≈ 0.03 each second |
| Size | ~0.25 GB each year, ~1.2 GB after 5 years | |
| Freshness | Free slots and bookings: real time. Reports: the next day is sufficient | |
| Down for 10 minutes | ~10 bookings and ~100 lookups fail; the app cannot show or book | 1–2 bookings on paper |
| RPO / RTO (target, ADR-2) | Lose ≤ 5 minutes (≈ 5 bookings) / recover in ≤ 1 hour (≈ 60 bookings on paper) | ≤ 1 booking / ~10 on paper |
| Measured (D3, D4; seed with 182,147 appointments) | Q1 free slots 0.4 ms (SQL), ~1 ms through the function (~13 ms for the first call in a new session); Q2 0.12 ms with the index (10.7 ms without); slowest reports Q8 ~150 ms, Q5 ~140 ms; 20 bookings for one slot at once → 1 success, 19 errors | |

**What we store where:** all tables (clinics, doctors, patients, types, shifts, appointments, payments) and the reports in **one PostgreSQL database**, schema `medislot` (ADR-1). Medical notes and their old versions in the same database, in separate tables behind `GRANT` + RLS (ADR-3). Backups on separate storage: 7 nightly base backups + 7 days of WAL (ADR-2).

## ADR-1: PostgreSQL alone. No Redis cache, no DuckDB analytics store

### Context
Do we need a second store: a cache for free slots, or an analytics store for reports? Our load is ~0.06 writes and ~0.2 reads each second, < 1.5 GB after 5 years; one PostgreSQL server can usually do thousands of writes each second and hold hundreds of GB (S10). Free slots must be correct in real time; reports can be one day old. The two rules that must never break (no double booking, no wrong note access) are in PostgreSQL (`EXCLUDE`, RLS); a copy in a second store is outside them.

### Options considered
| Option | Pros | Cons |
|---|---|---|
| **1. PostgreSQL only** | One system to secure, back up and monitor. `EXCLUDE` and RLS protect all data. All 8 queries ≤ 150 ms on 182,147 appointments | Reports share the server with bookings |
| 2. + Redis cache for free slots | Lookups < 1 ms | Not needed: Q1 already ~1 ms at 0.2 calls each second. An old cache shows a booked slot as free; invalidation on each booking and cancellation; a second system to secure |
| 3. + DuckDB for reports (nightly copy) | Fast scans of many rows (S09: 3 million orders) | ~115,000 rows each year; Q5 takes ~140 ms on 18 months of data. A nightly job. Patient data outside RLS |

A document store (MongoDB) or `JSONB` for notes is also not needed: notes are free text, so `TEXT` is sufficient.

### Decision
**Option 1.** The critical rules are inside PostgreSQL, and the measured times are far below the targets (200 ms for Q1/Q2, 5 s for reports). A second store adds risk and work but solves no problem we have.

### Consequences
**Easier:** one system to secure and back up; no old free slots from a cache. **Harder:** reports share the server; D3 indexes must stay correct when queries change. **Operate:** `pg_stat_statements` for slow queries; Q1 and booking `INSERT` time at the peak. **Revisit when:** reports slow bookings (> 500 ms at the peak) → read replica or a DuckDB copy without names; lookups reach ~1,000 each second → a cache (keep `EXCLUDE` as the final check); data reaches hundreds of GB → partition by month; full-text search in notes → first `tsvector`.

## ADR-2: Backups and recovery: lose ≤ 5 minutes, recover in ≤ 1 hour

### Context
How much data can we lose (**RPO**) and how long can we be down (**RTO**), and at what cost? At the peak we write ~1 booking each minute; clinics are open 08:00–20:00 only. **Losing a day** = ~400 bookings, notes and payments we cannot make again, and their slots can be booked twice after the restore. **Losing 5 minutes** = ~5 bookings (≤ 1 per clinic), re-entered from the app confirmation, call or receipt. **Downtime:** 10 minutes or 1 hour can run on paper with the printed schedule; half a day cannot. Risks: server or disk failure, a wrong admin `UPDATE`, a failed migration (`DELETE` is not possible: no role has it).

### Options considered
| Option | Pros | Cons |
|---|---|---|
| 1. Nightly `pg_dump` only | Simple; 7 files < 10 GB | RPO 24 hours: up to ~400 bookings lost |
| **2. Nightly base backup + WAL every 5 minutes** | RPO 5 minutes (~5 bookings); restore to any minute of the last 7 days; ~25 GB ≈ $0.60 each month | Two jobs to operate; more restore steps |
| 3. Hot standby, or WAL every second | RPO ~1 second | A second server at all hours, or 86,400 WAL files of 16 MB ≈ 1.4 TB each day (nearly empty), to protect ~5 bookings |

Storage of option 2, worst case: 144 WAL files (one each 5 minutes, 12 open hours) × 16 MB ≈ 2.3 GB each day × 7 days ≈ 16 GB, plus 7 base backups ≤ 1.2 GB ≈ 8 GB; ≈ 25 GB × $0.023 each GB each month (Amazon S3 Standard) ≈ $0.60.

### Decision
**Option 2:** ≤ 1 lost booking per clinic for almost no cost. Each night after closing, a **base backup** (`pg_basebackup`: a physical copy that WAL can be replayed onto; a `pg_dump` cannot be); keep **7**. WAL archived at least every 5 minutes (`archive_timeout = 300`), kept since the oldest base backup (**7 days**); each night delete the oldest base backup and the WAL before the new oldest one. Restore = the last base backup before the chosen time + replay WAL to that time. Backups on separate storage. **RTO ≤ 1 hour:** < 1.5 GB restores in minutes; the rest is to decide and check.

### Consequences
**Easier:** undo a wrong `UPDATE` to the minute, also days later. **Harder:** two jobs; a mistake found after more than 7 days cannot be undone. **Operate:** check each morning that the backup and WAL archive worked (`pg_stat_archiver`); a test restore every 3 months, timed ("a backup that you never restored is a hope", S12); clinics print tomorrow's schedule each evening; backups contain notes, so protect them like the database. **Host:** Supabase makes daily backups; PITR is a paid add-on, without it RPO is 24 hours. **Revisit when:** bookings grow ~15× (5 minutes becomes more than reception can re-enter) or clinics take bookings at night → hot standby.

## ADR-3: Access to medical notes: separate table + GRANT + RLS + one role for each doctor

### Context
The twist: notes are free text and sensitive (Thai PDPA: health data). Treating doctors read; the head doctor reads all notes of the clinic; only the author edits; the patient reads own notes in the app; reception and analysts never; nothing is deleted and old versions are kept. ~30 doctors, ~20,000 patients, ~100,000 notes each year; doctors read notes ~0.02 times each second at the peak.

### Options considered
| Option | Pros | Cons |
|---|---|---|
| 1. Note column in `appointments`; the application decides who sees it | Simple database | Everyone who reads appointments reads notes; one app bug shows all notes; SQL tools ignore the check |
| 2. Separate table + `GRANT` for each role | Stops reception and analysts ("permission denied") | `GRANT` is per table: every doctor reads every patient's notes |
| **3. Separate table + `GRANT` + RLS + one role for each doctor** | Doctors see only own patients; heads read the clinic's notes but cannot edit; the app sees one patient; the real login cannot be faked | One role per doctor; more policies to test |

### Decision
**Option 3:** only it enforces "treating doctor only" inside the database, so it holds when the app has a bug. `medical_note_versions` keeps each old text; no role can delete. D2 tests 28–44, 73, 74 and 79 show each rule.

### Consequences
**Easier:** rules hold with app bugs and SQL tools. **Harder:** a role for each new doctor, `LOGIN` removed when a doctor leaves; the app must set `app.patient_id` correctly; each policy tested as each role. **Operate:** nobody works as the owner (it ignores RLS); backups need the same protection; watch the RLS cost in `EXPLAIN` (index on `medical_notes.appointment_id`, D3). **Revisit when:** referrals (a doctor needs notes before the first booking), sharing notes with another clinic, or a law requiring a log of each read (audit table).
