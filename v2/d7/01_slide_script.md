# D7. Slide script (draft)

This is a draft for the slides and for what each speaker says. We make the real slides together later.

- **Time:** 15 minutes, then 10 minutes of questions, then 1 individual question for each member.
- **Maximum:** 12 slides.
- **Each member speaks.** "Speaker 1–4" are placeholders. Put the names in later. If the team has 3 members, Speaker 1 also does the part of Speaker 4.
- **Brief flow:** case and requirements (2 min) → schema (4 min) → live query demo (3 min) → critical write (3 min) → architecture decision (3 min).

## Before the defence (checklist)

1. Run `d2/04_schema.sql`, `d3/02_seed.sql` and `d3/06_indexes.sql` on the demo database **on the morning of the defence**. The seed uses dates relative to today. The seed takes ~2 minutes. On Supabase, run `SET statement_timeout = 0;` first in the same session.
2. Run `d2/09_schema_tests.sql`: the result must be `79 passed, 0 failed`.
3. Run `d3/03_queries.sql`: all 8 checks must be `ok = t`.
4. Open DBeaver with 2 SQL editors on **separate connections**, both in **manual commit** mode (refer to `d4/03_two_session_live_demo.sql`).
5. Find a free slot for the D4 demo (block 0 of `d4/03_two_session_live_demo.sql`). Write it down.
6. Have screenshots of each demo step on a backup slide, in case the network or the laptop fails.

---

## Slide 1. MediSlot (Speaker 1, 0:20)

**On the slide:** title, team names, "Case 1: clinic appointment booking", one line: "6 clinics in Bangkok. One PostgreSQL database."

**Say:** "We are team X. Our case is MediSlot: 6 private clinics in Bangkok. Patients book doctors, and doctors work shifts at different clinics."

## Slide 2. Users and the 8 questions (Speaker 1, 0:50)

**On the slide:** 5 users with one verb each (patient books, reception registers, doctor writes notes, head doctor reads clinic notes, analyst reads reports). The 8 questions as 8 short labels.

**Say:**
- "We have 5 user types. Each user type is also a database role."
- "The 8 questions: free slots, patient visits, no-show rate, busiest hours, revenue, cancellations, inactive patients, waiting time."
- "We wrote an exact definition for each question. Example: no-show rate = no-shows divided by completed plus no-shows. Cancelled appointments do not count."

## Slide 3. Numbers that control the design (Speaker 1, 0:50)

**On the slide:** a table with 3 columns: number → decision.

| Number | Decision |
|---|---|
| ~400 bookings each weekday, 0.02 writes each second at the peak | PostgreSQL alone (ADR-1) |
| ~0.25 GB each year | No partitions, fast restore |
| Free slots: real time | No cache |
| RPO 5 min, RTO 1 hour | Base backup + WAL every 5 minutes |

**Say:** "Our numbers are small. 400 bookings each weekday is 0.02 writes each second. These numbers control our decisions. For example, we do not need a cache or a second database."

## Slide 4. The schema (Speaker 2, 1:30)

**On the slide:** the ER diagram (`d2/03_dbdiagram.png`). Mark `appointments` (main table) and `medical_notes` (sensitive).

**Say:**
- "9 tables. `appointments` is the main event table. It connects patient, doctor, shift and type."
- "A doctor works at many clinics, so `shifts` is the junction table between doctors and clinics."
- "The clinic is not in `appointments`. It comes from the shift. A copy of the clinic is a transitive dependency."
- "Payments are a ledger: a failed attempt, a payment and a refund are separate rows. Nobody changes a row."

## Slide 5. Rules are constraints (Speaker 2, 1:30)

**On the slide:** 4 rules → 4 tools.

| Rule | Tool |
|---|---|
| A doctor is never double-booked | `EXCLUDE` constraint |
| The appointment is inside the shift | Trigger (a `CHECK` sees only one row) |
| Status moves only forward | Trigger |
| Nobody types a price | Column `GRANT` + trigger |

**Say:**
- "Each business rule is in the database, not in the application."
- "A CHECK can see only one row. The shift is in a different table, so this rule must be a trigger."
- "The database sets the price at the time of the booking. Reception cannot send a price."

## Slide 6. 3NF and tests (Speaker 2, 1:00)

**On the slide:** "3NF, with 3 copies on purpose": `doctor_id`, `ends_at` (the `EXCLUDE` needs them in the row), `price_thb` (the price at the time of the booking). Below: "79 automatic tests, 79 pass."

**Say:**
- "The schema is in 3NF. We copy 3 columns on purpose. Each copy has a control. Example: a composite foreign key keeps `doctor_id` equal to the doctor of the shift."
- "We have 79 automatic tests. To make sure the tests really test, we removed the double-booking constraint: 5 tests failed."

## Slide 7. LIVE: the queries (Speaker 3, 2:00)

**On the slide:** "Live demo", and the list: Q1, Q7, a check query.

**Do (in DBeaver):**
1. Q1: `SELECT * FROM free_slots(7, (now() AT TIME ZONE 'Asia/Bangkok')::date + 2, 'consultation');` → show the free times and the clinic of each shift. (Do not use `current_date`: on a server in UTC, it can be one day before the Bangkok date.)
2. Q7 (inactive patients) → ~1,300 patients (1,315 on 16 Dec). "We use LEFT JOIN. An INNER JOIN loses the ~290 patients who never booked."
3. Q7-check → `ok = t`. "Each question has a second query with a different method. All 8 checks are true."

**Say:** "All times are in UTC in the database. The queries use Bangkok time. For example, insurance pays at night, so 480 payments are in a different month in UTC."

## Slide 8. Indexes: before and after (Speaker 3, 1:00)

**On the slide:** the table from `d3/07_explain_before_after.md`.

| Query | Before | After |
|---|---|---|
| Q2 patient visits (182,147 appointments) | Seq scan, 182,115 rows removed, 10.7 ms | Index scan, 0.12 ms |
| Q2 at 1/4 of the data (44,738 appointments) | 3.1 ms | 0.07 ms |
| Q1 free slots | 542 shifts read | 1 shift read |

**Say:**
- "Q2 read all appointments to find 32 rows. With the index, it reads only the rows of the patient. The time does not grow with the table."
- "Q1 was already fast. The EXCLUDE constraint made a GiST index, and Q1 already used it."
- "The cost: ~9 MB of disk space and a few microseconds for each insert. We have 0.02 inserts each second."

## Slide 9. The critical write (Speaker 4, 1:00)

**On the slide:** the `EXCLUDE` constraint (3 lines of SQL) and a small timeline: A inserts → B waits → A commits → B gets an error.

**Say:**
- "Two patients book the same doctor at the same moment. Exactly one must succeed."
- "The rule is one constraint: the same doctor, time ranges that overlap, not cancelled."
- "UNIQUE is not sufficient. A 15-minute visit at 10:15 is inside a 60-minute procedure at 10:00. The start times are different."
- "If B inserts while A did not commit, B waits. Then B gets an error. The application needs no lock."

## Slide 10. LIVE: two sessions (Speaker 4, 2:00)

**Do:** follow `d4/03_two_session_live_demo.sql`.
1. Editor A: `BEGIN` and `INSERT`. Do not commit.
2. Editor B: the same slot. **Show that B waits.**
3. Editor A: `COMMIT`. **B gets the error at once.**

**On the slide (backup):** the result of the automatic test: "20 sessions at the same moment: 1 success, 19 errors". "Without the constraint: 2 bookings for 1 slot."

**Say:** "We also tested 20 sessions at the same moment: 1 success, 19 errors, 4 runs of 4. And we tested the wrong method, check then insert: it gave 2 bookings for one slot."

## Slide 11. The twist: who reads the medical notes? (Speaker 1 or 2, 1:30)

**On the slide:** the table "who can read / write / edit" (`d2/08_access_control.md`, section 1) and "3 layers: separate table → GRANT → row-level security".

**Say:**
- "Notes are in their own table. Reception and analysts get 'permission denied'."
- "Each doctor has a database role. Row-level security shows a doctor only the notes of patients that the doctor treats."
- "Only the author can edit a note. Each old version is kept, with the real editor."
- "Limit: the owner ignores RLS, so nobody uses the owner account for daily work."

## Slide 12. Architecture decision and AI use (Speaker 3 or 4, 1:30)

**On the slide:**
- "ADR-1: PostgreSQL alone." Options: + Redis, + DuckDB, + MongoDB. "Not needed: Q1 takes ~1 ms at 0.2 calls each second. The slowest report takes ~150 ms."
- "Revisit when: reports make bookings slower, or ~1,000 lookups each second."
- "AI log: 17 entries. Example: the D4 test found that the triggers worked only with `SET search_path`."

**Say:**
- "We compared Redis, DuckDB and a document store. All our rules are in PostgreSQL. A second store holds copies outside these rules, and does not solve a problem that we have."
- "We used AI for drafts. We checked each answer with a test. Our best example: our own concurrency test found a bug in the AI-written triggers."
- "We wrote all documents in Simplified Technical English, so each member can read and explain them."
- "Thank you. Questions?"

---

## Time plan

| Part | Slides | Speaker | Time |
|---|---|---|---|
| Case and requirements | 1–3 | 1 | 2:00 |
| Schema | 4–6 | 2 | 4:00 |
| Live query demo | 7–8 | 3 | 3:00 |
| Critical write | 9–10 | 4 | 3:00 |
| Twist and architecture decision | 11–12 | 1 / 2 / 3 / 4 | 3:00 |
| **Total** | 12 | | **15:00** |
