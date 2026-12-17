# D7. Slide script

What is on each slide and what each speaker says. The slides are `03_slides.pdf`.

- **Time:** 15 minutes, then 10 minutes of questions, then 1 individual question for each member.
- **Maximum:** 12 slides.
- **Each member speaks.** Minnie: slides 1–3, 7–8, 11–12 (8:00). Yan: slides 4–6, 9–10 (7:00). In the individual questions, each member can get a question about any part.
- **Brief flow:** case and requirements (2 min) → schema (4 min) → live query demo (3 min) → critical write (3 min) → architecture decision (3 min).

## Before the defence (checklist)

1. Run `d2/04_schema.sql`, `d3/02_seed.sql` and `d3/06_indexes.sql` on the demo database **on the morning of the defence**. The seed uses dates relative to today. The seed takes ~2 minutes. On Supabase, run `SET statement_timeout = 0;` first in the same session.
2. Run `d2/09_schema_tests.sql`: the result must be `79 passed, 0 failed`.
3. Run `d3/03_queries.sql`: all 8 checks must be `ok = t`.
4. Open DBeaver with 2 SQL editors on **separate connections**, both in **manual commit** mode (refer to `d4/03_two_session_live_demo.sql`).
5. Find a free slot for the D4 demo (block 0 of `d4/03_two_session_live_demo.sql`: the next free slots of doctor 7 in the next 7 days). Write it down.
6. Have screenshots of each demo step on a backup slide, in case the network or the laptop fails.
7. Our numbers are from 16 Dec. Say at the start of the query demo: "The seed and the queries use dates relative to today, so today's numbers are a little different. Every check query still returns `ok = t`."

---

## Slide 1. MediSlot (Minnie, 0:20)

**On the slide:** title, team names, "Case 1: clinic appointment booking", one line: "6 clinics in Bangkok. One PostgreSQL database."

**Say:** "We are Yan and Minnie. Our case is MediSlot: 6 private clinics in Bangkok. Patients book doctors, and doctors work shifts at different clinics."

## Slide 2. Users and the 8 questions (Minnie, 0:50)

**On the slide:** 6 users with one verb each (patient books in the app, reception registers, doctor writes notes, head doctor reads clinic notes, analyst reads reports, administrator sets up clinics, doctors and shifts). The 8 questions as 8 short labels. Q8 label: "visit start − booking time, completed visits only". A small line with the statuses: appointment `booked`, `completed`, `cancelled`, `no_show`; payment `paid`, `failed`, `refunded`.

**Say:**
- "We have 6 user types. In the database: 4 roles (patient app, reception, doctor, analyst), plus one role for each doctor, plus the owner for the administrator. The head doctor is a doctor with one extra RLS policy, not a separate role."
- "Patients do not log in to the database. They use the patient app. The app connects as one role and tells the database which patient is logged in."
- "The 8 questions: free slots, patient visits, no-show rate, busiest hours, revenue, cancellations, inactive patients, waiting time."
- "We wrote an exact definition for each question. Example: no-show rate = no-shows divided by completed plus no-shows. Cancelled appointments do not count."

## Slide 3. Numbers that control the design (Minnie, 0:50)

**On the slide:** 4 big numbers, each with a small calculation, and a table: requirement → decision → why.

| Big number | Calculation |
|---|---|
| ~400 bookings each weekday (~80 each weekend day) | ~25 doctors × ~16 visits (80% of an 8-hour shift) |
| 0.02 bookings each second at the peak | busiest hour = 15% × 400 = 60 → 60 ÷ 3,600 s |
| 0.2 free-slot lookups each second | ~10 lookups for each booking × 60 = 600 an hour ÷ 3,600 s |
| ~0.25 GB new data each year | ~115,000 appointments + notes + payments ≈ 175 MB × 1.3 |

| Requirement | Decision | Why |
|---|---|---|
| Busiest hour: 60 bookings, 600 lookups | One PostgreSQL server, no queue, no cache (ADR-1) | One server does thousands of writes each second. We need 0.02 |
| Free slots correct now, reports next day | No copy of slot data outside PostgreSQL | A cache can be old and show a booked slot as free |
| Free slots and visit list < 200 ms | 3 indexes for Q1 and Q2 (D3) | Measured: Q2 0.12 ms (10.7 ms without) |
| Lose ≤ 5 min, recover in ≤ 1 h | Base backup each night + WAL every 5 minutes (ADR-2) | 5 min ≈ 5 bookings (≤ 1 at each clinic). 1 h ≈ 60 bookings on paper |
| Never: double booking, wrong note access, double charge, deletion | Constraints, triggers, GRANT, RLS | The database stops them, also if the application has a bug |

**Say:** "Our numbers are small. 400 bookings each weekday is 0.02 writes each second. These numbers control our decisions. For example, we do not need a cache or a second database."

## Slide 4. The schema (Yan, 1:30)

**On the slide:** the ER diagram (`d2/03_dbdiagram.png`). Mark `appointments` (main table) and `medical_notes` (sensitive).

**Say:**
- "9 tables. `appointments` is the main event table. It connects patient, doctor, shift and type."
- "A doctor works at many clinics, so `shifts` is the junction table between doctors and clinics."
- "The clinic is not in `appointments`. It comes from the shift. A copy of the clinic is a transitive dependency."
- "Payments are a ledger: one row for each money event, and nobody changes a row. A refunded visit has 2 rows: the paid row and the refunded row. Revenue = paid − refunded."

**Backup slide:** the dbdiagram.io screenshot with the column types (`INT` identity keys, `TEXT` + `CHECK`, `NUMERIC(10,2)` for money, `TIMESTAMPTZ` for times, `DATE` for the date of birth).

## Slide 5. Rules are constraints (Yan, 1:30)

**On the slide:** rules → tools, and the code of rule 1 (the critical write). Title of the code box: "Rule 1 = the critical write, in 6 lines (1 of 4 EXCLUDE constraints)".

| Rule | Tool |
|---|---|
| 1. A doctor is never double-booked | `EXCLUDE` constraint `appointments_no_double_booking` |
| 2. A patient is in one place at a time | `EXCLUDE` constraint `appointments_no_patient_overlap` |
| 3. The appointment is inside the shift | Trigger `appointments_fill_and_check`: sets `ends_at` and the price, rejects a time outside the shift |
| 4. Status moves only forward | Trigger `appointments_status_rules`: new = booked; then cancelled, or completed / no_show after the start |
| 5. Nobody types a price or a date | Column `GRANT` + the trigger + the default `booked_at = now()` |
| 6. Nobody deletes | No `DELETE` grant, `ON DELETE RESTRICT` on each foreign key |

Small line: "4 EXCLUDE constraints: doctor double booking, patient overlap, shift overlap, touching shifts at one clinic. All rules: `d2/06`."

**Say:**
- "Each business rule is in the database, not in the application."
- "A CHECK can see only one row. The shift is in a different table, so this rule must be a trigger."
- "The database sets the price at the time of the booking. Reception cannot send a price."

## Slide 6. 3NF and tests (Yan, 1:00)

**On the slide:** "3NF, with 2 deliberate copies": `doctor_id` and `ends_at`. Why: an `EXCLUDE` constraint can only use the columns of its own row. Separate box: "`price_thb` is NOT a copy: the price at the time of the booking (the list price changed from 700 to 800)". Below: "79 automatic tests, 79 pass."

**Say:**
- "The schema is in 3NF, with 2 deliberate copies: `doctor_id` and `ends_at`. Strictly, they are transitive dependencies. The EXCLUDE constraint needs them, because it can only see its own row."
- "Each copy has a control: a composite foreign key keeps `doctor_id` equal to the doctor of the shift, and the trigger calculates `ends_at`. Nobody types them."
- "`price_thb` is not a copy. It is a different fact: the price when the patient booked."
- "We have 79 automatic tests. To make sure the tests really test, we removed the double-booking constraint: 5 tests failed."

## Slide 7. LIVE: the queries (Minnie, 2:00)

**On the slide:** the table of the 8 results with their checks (16 Dec, seed with 182,147 appointments: `d3/04`), and "Live demo": Q1, Q7, Q7-check.

**Do (in DBeaver):**
1. Q1: `SELECT * FROM free_slots(7, (now() AT TIME ZONE 'Asia/Bangkok')::date + 2, 'consultation');` → show the free times and the clinic of each shift. (Do not use `current_date`: on a server in UTC, it can be one day before the Bangkok date.) On Friday 18 Dec, `+ 2` = Sunday 20 Dec: doctor 7 has a short shift. When you practise on a day before a day off of doctor 7 (for example on Thursday: Saturday), the list is empty: use `+ 1`.
2. Q7 (inactive patients) → ~1,300 patients (1,315 on 16 Dec). "We use LEFT JOIN. An INNER JOIN loses the ~290 patients who never booked."
3. Q7-check → `ok = t`. "Each question has a second query with a different method. All 8 checks are true."

**Say:** "All times are in UTC in the database. The queries use Bangkok time. For example, insurance pays at night, so 480 payments are in a different month in UTC."

## Slide 8. Indexes: before and after (Minnie, 1:00)

**On the slide:** the table from `d3/07_explain_before_after.md` (median of 5 runs, 16 Dec, PostgreSQL 17, local), and the line: "Automatic: PRIMARY KEY / UNIQUE → B-tree, EXCLUDE → GiST. Not automatic: foreign keys. We added 3 B-tree indexes."

| Query | Before | After |
|---|---|---|
| Q2 patient visits (182,147 appointments) | Seq scan, 182,115 rows removed, 10.7 ms | Index scan, 0.12 ms |
| Q2 at 1/4 of the data (44,738 appointments) | 3.1 ms | 0.07 ms |
| Q1 free slots | 542 shifts read | 1 shift read |

**Say:**
- "Q2 read all appointments to find 32 rows. With the index, it reads only the rows of the patient. The time does not grow with the table."
- "The Q2 index is `appointments_patient_starts_idx`: a B-tree on 2 columns, `patient_id` and `starts_at`. `patient_id` is a foreign key, and PostgreSQL does not index foreign keys automatically."
- "Q1 was already fast. The EXCLUDE constraint made a GiST index, and Q1 already used it. Our new index, on the doctor and the Bangkok date, reads 1 shift, not 542."
- "The cost: ~9 MB of disk space and a few microseconds for each insert. We have 0.02 inserts each second."

## Slide 9. The critical write (Yan, 1:00)

**On the slide:** the `EXCLUDE` constraint (3 lines of SQL) and a small timeline: A inserts → B waits → A commits → B gets an error.

**Say:**
- "Two patients book the same doctor at the same moment. Exactly one must succeed."
- "The rule is one constraint: the same doctor, time ranges that overlap, not cancelled."
- "UNIQUE is not sufficient. A 15-minute visit at 10:15 is inside a 60-minute procedure at 10:00. The start times are different."
- "If B inserts while A did not commit, B waits. Then B gets an error. The application needs no lock."

## Slide 10. LIVE: two sessions (Yan, 2:00)

**Do:** follow `d4/03_two_session_live_demo.sql`: two patients book in the patient app.
1. Editor A = patient 4208: `BEGIN` and `INSERT`. Do not commit.
2. Editor B = patient 204: the same slot. **Show that B waits.**
3. Editor A: `COMMIT`. **B gets the error at once.**

**On the slide (backup):** the result of the automatic test: "20 sessions at the same moment: 1 success, 19 errors". "Without the constraint: 2 bookings for 1 slot."

**Say:** "Patient 204 cannot see the booking of patient 4208, because RLS shows patients only their own rows. But the EXCLUDE constraint checks all rows. The rule does not depend on what a user can see."

**Say:** "We also tested 20 sessions at the same moment: 1 success, 19 errors, 4 runs of 4. And we tested the wrong method, check then insert: it gave 2 bookings for one slot."

## Slide 11. The twist: who reads the medical notes? (Minnie, 1:30)

**On the slide:** the table "who can read / write / edit" (`d2/08_access_control.md`, section 1) and "3 layers: separate table → GRANT → row-level security".

**Say:**
- "Notes are in their own table. Reception and analysts get 'permission denied'."
- "Each doctor has a database role. Row-level security shows a doctor only the notes of patients that the doctor treats."
- "Only the author can edit a note. Each old version is kept, with the real editor."
- "Limit: the owner ignores RLS, so nobody uses the owner account for daily work."

**Do (live, 1 minute):** `d7/05_twist_live_demo.sql`. Reception → permission denied. Notes of patients that doctor 7 never treated: the owner sees them, doctor 7 sees 0. Doctor 7 edits a note of a different doctor → `UPDATE 0`. The patient app → only its own rows.

**If asked:** "A treating doctor reads all notes of the patient, also the notes of other doctors. Access starts when the appointment is booked. Both are D1 rules. A stricter version: only patients with a visit in the last N months."

## Slide 12. Architecture decision and AI use (Minnie, 1:30)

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
| Case and requirements | 1–3 | Minnie | 2:00 |
| Schema | 4–6 | Yan | 4:00 |
| Live query demo | 7–8 | Minnie | 3:00 |
| Critical write | 9–10 | Yan | 3:00 |
| Twist and architecture decision | 11–12 | Minnie | 3:00 |
| **Total** | 12 | | **15:00** |
