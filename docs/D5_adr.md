# D5. Architecture Decision Records: MediSlot

Draft for Checkpoint 2 (Tue 15 Dec 2026). Numbers come from `D1_requirements.md`.

## What we store where

| Data | Store | Why |
|---|---|---|
| Clinics, doctors, patients, shifts, appointment types | PostgreSQL (`medislot` schema) | Small reference data with strict keys and foreign keys |
| Appointments (main event table) | PostgreSQL | The critical write needs a constraint (`EXCLUDE`) and transactions |
| Payments (a ledger: paid, failed, refunded) | PostgreSQL | Money needs all-or-nothing writes and the "never paid twice" index |
| Medical notes and their old versions | PostgreSQL, separate tables | Sensitive: protected by `GRANT` + row-level security (ADR-2) |
| Reports (Q3–Q8) | PostgreSQL, same database | Volumes are tiny (ADR-1) |
| Roles and passwords | PostgreSQL's own role system | Never in our own tables |

Nothing is stored outside PostgreSQL. ADR-1 explains why; ADR-2 covers the twist.

---

# ADR-1: Use PostgreSQL alone, with no cache and no analytics store

## Context

MediSlot runs 6 clinics with about 30 doctors and 20,000 patients. It books about **400 appointments a day** (about **150,000 a year**). In the busiest hour about **60 bookings** arrive (≈ 0.02 per second) and about **600 free-slot lookups** (≈ 0.2 per second). All data grows by **under 1 GB a year**.

Free slots and bookings must be **exactly current**: a slot shown as free that is already taken would lead to a double booking. Reports (no-show rate, busiest hours, revenue, cancellations, inactive patients, waiting time) can be **up to one day old**.

Two things must never happen: a doctor or patient double-booked, and a medical note read by someone not allowed to. Both are enforced inside the database (`EXCLUDE` constraints, `GRANT` and row-level security).

For comparison, one well-configured PostgreSQL server handles **thousands of simple writes per second and hundreds of GB** (S10 rule of thumb). MediSlot is thousands of times below both limits.

## Options considered

1. **PostgreSQL only.**
   - Pros: one system to run, back up and secure. Constraints, triggers and row-level security all apply to every read and write. Free slots are always exactly current, with no cache to keep in sync.
   - Cons: reports run on the same database as bookings, so a heavy report could slow bookings down if volumes grew a lot.

2. **PostgreSQL + Redis cache for free slots.**
   - Pros: free-slot lookups in under a millisecond.
   - Cons: ~0.2 lookups per second doesn't need it. The cache can be out of date, which is exactly what must not happen for free slots: a stale "free" slot leads to a failed or double booking attempt. It adds a second system to run and to secure, and every booking and cancellation must update the cache too.

3. **PostgreSQL + DuckDB / Parquet export for reports (OLAP).**
   - Pros: column storage scans large tables fast, as in HW3 (3 million rows in about 24 ms). Reports would never compete with bookings.
   - Cons: at 150,000 rows a year, PostgreSQL answers the 8 questions in milliseconds with the right indexes. A nightly export adds a job to schedule and monitor, the copy is up to a day old, and the medical-note access rules would have to be rebuilt outside PostgreSQL.

## Decision

**PostgreSQL alone (option 1).** Our numbers are far below what one server handles, and the two "must never happen" rules are enforced by PostgreSQL features (constraints, transactions, `GRANT`, row-level security). Every extra store would hold a copy of the data outside those protections and add something else to run, for no measurable gain.

## Consequences

- **Easier:** one database to back up, monitor and secure; the critical write and access rules live in one place; free slots are always current; the live demo runs entirely in DBeaver.
- **Harder:** reports and bookings share one server, so report queries need indexes (D3 shows the plans before and after) and heavy reports should run outside clinic hours.
- **To monitor:** slow queries (`pg_stat_statements`, already enabled on our Supabase project), table and index size, and booking latency during the Monday morning peak.
- **Revisit when:**
  - reports start slowing down bookings (for example, a report taking more than a few seconds during clinic hours): first add a **read replica** for reports, then a **DuckDB / Parquet export** if that isn't enough;
  - free-slot lookups reach **thousands per second** (for example, after opening online booking to the public): consider a cache, with bookings still checked by the `EXCLUDE` constraint;
  - data approaches **hundreds of GB** (roughly 100× more clinics): consider partitioning `appointments` by month.

---

# ADR-2: Protect medical notes with a separate table, GRANT, row-level security and one role per doctor

## Context

Medical notes are free text and sensitive. The rules (D1): every doctor treating a patient can read that patient's notes; each clinic's head doctor can read every note of appointments at that clinic; only the author can write and edit a note; the patient can read their own notes but not change them; reception and analysts can't read notes at all; nobody can delete a note, and old versions must be kept. In D1, ~400 appointments a day means up to ~400 new notes a day.

## Options considered

1. **Notes as a column on `appointments`.**
   - Pros: simplest.
   - Cons: anyone who can read appointments (reception, analysts, the patient app) could read the notes. Column privileges help, but every new query or view risks exposing them.

2. **Separate table + `GRANT` only.**
   - Pros: reception and analysts get "permission denied".
   - Cons: `GRANT` works on whole tables: either every doctor reads every patient's notes, or none do. It can't express "only patients you treat".

3. **Separate table + `GRANT` + row-level security, with one database role per doctor.**
   - Pros: `GRANT` blocks the wrong roles completely; RLS limits doctors to their own patients' rows (and head doctors to their clinic's notes, read only) and the patient app to its own patient; the doctor's identity comes from their login (`current_user` mapped through `doctors.db_user`), so it can't be faked.
   - Cons: one role per doctor to create (a short loop in the seed); policies must be tested as each role, not as the owner.

4. **Separate database or application-level encryption.**
   - Pros: strongest isolation.
   - Cons: breaks the link between notes and appointments that the RLS rules rely on, and adds key management; far beyond what 6 clinics need.

## Decision

**Option 3.** It is the only option that enforces every rule in D1 inside the database, whatever the app does. Edits copy the old text into `medical_note_versions` (trigger), and no role has `DELETE`, so nothing is ever lost.

## Consequences

- **Easier:** the rules hold even if the app has a bug; the live demo shows them with `SET ROLE` (doctor, other doctor, reception, patient app).
- **Harder:** every new doctor needs a role; every policy must be tested as the real role; queries run by the table owner see everything.
- **Known limits:** the owner account and superusers bypass RLS, so staff must never use it; a doctor gets read access as soon as any appointment with the patient is booked, even a future one.
- **Revisit when:** the clinic needs finer rules (for example, only notes from the last two years, or only the doctor's own specialty), patients log in directly, or regulations require encryption at rest beyond what Supabase provides.
