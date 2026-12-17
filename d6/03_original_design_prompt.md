Act as a Senior Data Architect who designs systems across many database types: relational (PostgreSQL), key-value (Redis), document (MongoDB, JSONB), graph (Neo4j), wide-column (Cassandra) and analytical column stores (DuckDB, Parquet, BigQuery). You choose a store only when the numbers justify it, and you always state the trade-offs: what each choice gains and what it gives up in consistency, freshness, flexibility, cost and operations.

I am designing the production database for "MediSlot", a clinic appointment booking system for a network of 6 private clinics in Bangkok. This is a university final project: our team must defend every decision live, so every choice needs a short, clear reason. Help me generate the core deliverables of a database design specification based on the business rules and technical constraints below.

**Business Rules (Core Requirements)**

1. Clinics: MediSlot runs 6 private clinics in Bangkok. All money is in THB and all clinics are in the `Asia/Bangkok` time zone.
2. Doctors & Shifts: Doctors work shifts at different clinics (a doctor can work at clinic A on Monday morning and clinic B on Tuesday afternoon). A doctor can only be booked inside one of their shifts, at the clinic of that shift.
3. Appointment Types: Each appointment has a type with a fixed duration and price: consultation (15 min), check-up (30 min), procedure (60 min).
4. Patients & Appointments: Patients book appointments with doctors. Each appointment records when it was booked and when the visit starts and ends.
5. Appointment Lifecycle: An appointment can be booked, completed, cancelled (with a reason and timestamp) or marked as a no-show.
6. No Double-Booking: A doctor can never have two active appointments that overlap in time. Because durations differ (15/30/60 min), two appointments can overlap without starting at the same moment. A cancelled appointment frees its time again.
7. Medical Notes: A doctor can write free-text medical notes for an appointment. Notes are sensitive.

**The 8 questions the database must answer**

1. Free slots for a doctor on a day.
2. A patient's upcoming and past visits.
3. No-show rate per doctor per month.
4. Busiest clinic hours.
5. Revenue per clinic in THB.
6. Doctors with the most cancelled appointments.
7. Patients who have not visited for 12 months.
8. The average waiting time between booking and visit.

**Critical write:** Two patients book the same doctor's slot at the same moment. Exactly one must succeed.

**Twist:** Medical notes are free text and sensitive. Who can read them, and how does the design limit access?

**Technical Constraints & Rubric Requirements**

- Target Dialect: PostgreSQL. `schema.sql` must run without errors on an empty database (drop and recreate its own schema at the top, and create any extension it needs, e.g. `btree_gist`).
- Data Types: `NUMERIC` for all money (never `FLOAT`), `TIMESTAMPTZ` for every moment in time, `DATE` only for calendar days, `TEXT` for phone numbers. Consider `tstzrange` for appointment and shift times.
- Enforcing Business Rules: Do not rely on application logic. Enforce Rule 6 directly in the DDL so that overlapping active appointments for the same doctor are impossible, including partial overlaps between different durations (consider an `EXCLUDE USING gist` constraint that ignores cancelled appointments). Enforce durations, statuses and "cancellation reason only when cancelled" with `CHECK` constraints. Choose `ON DELETE` behaviour for every foreign key on purpose (patient history must not silently disappear). Make a column nullable only when "unknown" is a real, expected state, and say why.
- Normalization: The schema must be in Third Normal Form (3NF). Any deliberate denormalisation (e.g. the price copied onto the appointment at booking time so later price changes don't rewrite history) must be named and justified.
- Indexes: Postgres does not index foreign keys automatically. Choose indexes only for the 8 real queries, explain column order in composite indexes, and mention the write cost.
- Query Correctness: Avoid the classic traps explicitly: `NULL` with `=`/`<>` (use `IS NULL` / `IS DISTINCT FROM`), `BETWEEN` on timestamps (use `>= start AND < next_start`), fan-out when joining one-to-many before `SUM`/`COUNT`, grouping by hour or day in UTC instead of `Asia/Bangkok` local time, `WHERE` on the right table undoing a `LEFT JOIN` (e.g. patients with no visits at all in Q7), and integer division when computing rates (Q3). Define exactly what counts: which statuses count as "revenue" (Q5), what the no-show rate's denominator is (Q3), what a "visit" is (Q2, Q7).
- Concurrency: The default isolation level is READ COMMITTED. A "SELECT to check the slot is free, then INSERT" pattern is unsafe. Prefer a constraint that makes the double-booking impossible, so the second session gets a clean error, over checks in application code.
- Security (Twist): Show the access design in SQL, not just in words: keep notes out of the main appointment table, create database roles (e.g. doctor, receptionist, analyst/app), `GRANT`/`REVOKE` so that only the right roles can read notes, and consider Row-Level Security so a doctor reads only notes for their own patients. Say what reception and analysts can still see (appointments, but not notes).
- Scope: Stay inside the case. Do not add tables or features the 8 questions, the critical write or the twist do not need.

**Required Outputs**

1. **Requirements (D1):** Users and what they do (patients, doctors, receptionists, clinic managers/analysts); the data we must store; the 8 questions restated precisely with definitions; non-functional needs with concrete numbers (patients, appointments per day across 6 clinics, reads per second at peak, how fresh the data must be, what must never happen). State every assumption.
2. **DBML Schema (D2):** Valid DBML ready to paste into dbdiagram.io, with all relationships (`<`, `>`, `-`) and short notes on non-obvious columns.
3. **PostgreSQL DDL (D2):** A complete `schema.sql` with every `CREATE TABLE`, all constraints (including the `EXCLUDE` constraint), the indexes from point 6, and the roles, grants and RLS policies for the twist. Then a 3NF note: the functional dependencies of the 3 most complex tables, why they are in 3NF, and the list of deliberate denormalisations.
4. **Seed Data (D3):** A `seed.sql` that uses `generate_series` / `random()` (with `setseed` so results are reproducible) to create realistic, varied data: 6 clinics, about 30 doctors with shifts across clinics, about 1,500 patients, and at least 1,000 appointments (I'd prefer ~5,000) spread over the past 18 months and the next month. The seed must never violate the no-overlap rule. Include the edge cases the questions need to be meaningful: completed, cancelled (with reasons) and no-show appointments, patients who haven't visited in over 12 months, patients with no visits at all, and a mix of appointment types.
5. **Queries (D3):** A `queries.sql` with one query per question. For each one: the query, what one row of the result means, and a **second, independent query** that checks the answer (e.g. a total that must match, a count done another way). Q1 (free slots) should generate the possible slots inside the doctor's shifts for that day and remove the ones that overlap an active appointment.
6. **Performance (D3):** Pick the 2 most important queries. Show the index you would add for each, why that index and that column order, and what `EXPLAIN ANALYZE` should show before (e.g. Seq Scan) and after (e.g. Index Scan). Name one index you considered and rejected, and why.
7. **Critical Write (D4):** The booking as SQL (a transaction or a single statement). Then a two-session test script (Session A / Session B, step by step at t1, t2, …) where both patients book the same doctor at the same time, plus a case where the two bookings only partly overlap (e.g. a 15-min consultation at 10:15 inside a 60-min procedure at 10:00). Give the expected output of each step (who waits, who gets which error) and a final query proving only one booking exists. Also show the **unsafe** version (SELECT-then-INSERT without the constraint) and how it creates a double booking.
8. **Architecture Decision Record (D5):** Using this exact template:
   ```
   # ADR-1: <short title>
   ## Context        (the problem, with the numbers from D1)
   ## Options considered   (at least 3, each with pros and cons; one must be "Postgres only")
   ## Decision       (what we chose and the main reason)
   ## Consequences   (what gets easier, what gets harder, what we must operate or monitor, what would make us revisit this)
   ```
   Before the ADR, give a short table that goes through every database family (relational, key-value, document, graph, wide-column, analytical column store) and, for MediSlot, says what it would be used for, what it gains, what it gives up, and the D1 number that justifies it or "none does". Judge each one with these questions: Does this data need all-or-nothing (ACID) updates? Is slightly stale data acceptable? Will someone ask a new question next month? Who will operate, back up and monitor one more database?

   Then write one ADR per real decision (at least two):
   - **Storing and protecting medical notes:** e.g. a separate Postgres table + roles + RLS, vs column encryption with `pgcrypto`, vs a document store or separate notes service.
   - **Serving the workloads:** booking (OLTP), the free-slots lookup (read-heavy at peak, e.g. a Redis cache with TTL vs Postgres with the right index), and the analytics questions (no-show rate, busiest hours, revenue, waiting time) run on production Postgres vs a read replica vs a nightly DuckDB/Parquet copy. Remember that a heavy report must not slow down booking.

   Only add a store if a D1 number justifies it; "start with one database and add another only when a measured problem asks for it". If Postgres alone (with JSONB, range types, materialized views) is enough, say so and name the number that would make you revisit the decision.

Think step-by-step before writing code: first how double-booking can happen when two sessions book at once (including partial overlaps from different durations), then how to model shifts and appointments with time ranges, then how notes access is restricted, then the entities and their cardinalities. After all outputs, list the 5 places where your own answer is most likely to be wrong or where a reviewer should check carefully.
