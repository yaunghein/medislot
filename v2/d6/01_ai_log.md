# D6. AI log: MediSlot

Each entry gives:

- **Prompt:** what we asked the AI.
- **AI answer:** what the AI gave.
- **What was wrong:** the mistake that we found.
- **How we checked:** the test or the calculation that showed the mistake.
- **Change:** what we changed, and the result of the test after the change.

Entries 1–8 are from the first version (v1, 13–14 Dec 2026). Entry 9 is from the S12 AI pair block. Entries 10–17 are from the second version (v2, 15 Dec 2026), with Claude Code. Evidence files: `02_migration_001_booking_channel.sql` (entry 9) and `03_original_design_prompt.md` (entry 1, the exact prompt text, not changed).

**Summary:** 17 entries. In each entry, the AI made at least one mistake, and we found it with a test, a calculation or a search.

---

## 1. First schema design (base version)

- **Prompt:** the "Senior Data Architect" prompt (`03_original_design_prompt.md`, the exact text). It gave the business rules, the 8 questions, the critical write and the twist.
- **AI answer:** the first D1, D2 and `schema.sql`.
- **What was wrong:** D1 gave "~400 appointments each day", but also "~2 bookings each second at the peak" and "~50 free-slot lookups each second". 2 bookings each second is 7,200 bookings in one hour. That is 18 days of bookings.
- **How we checked:** we multiplied the peak rate by 3,600 seconds and compared the result with the daily total.
- **Change:** we calculated the rates again from the daily number. 15% of 400 in the busiest hour = ~60 bookings in one hour = ~0.02 each second. ~10 lookups for each booking = ~0.2 each second.

## 2. Missing rule: a patient was able to have two bookings at the same time

- **Prompt:** "compare my version and my teammate's version, what is the difference?"
- **AI answer:** one `EXCLUDE` constraint that stops double booking of a doctor.
- **What was wrong:** no rule stopped two bookings of one patient at the same time (Dr A at Sukhumvit 10:00 and Dr B at Silom 10:05).
- **How we checked:** we inserted these two bookings. The database accepted both.
- **Change:** a second `EXCLUDE` constraint on `patient_id` + time range. The same test now stops the second booking (D2 test 4).

## 3. Too many rights: each doctor was able to change each appointment

- **Prompt:** the same comparison as entry 2.
- **AI answer:** `GRANT UPDATE (status) ON appointments TO doctor_role`.
- **What was wrong:** there was no row rule. Dr A was able to mark a patient of Dr B as a no-show. This also makes Q3 (no-show rate) wrong.
- **How we checked:** as `dr_a`, we ran an `UPDATE` on an appointment of Dr B. Before the fix, it changed 1 row.
- **Change:** row-level security on `appointments`: a doctor updates only rows where `doctor_id = current_doctor_id()`. The same `UPDATE` now changes 0 rows (D2 test 26).

## 4. The note history recorded the wrong person

- **Prompt:** "both doctors should be able to see the notes, but only the doctor who wrote it can rewrite it; should there be a no-delete policy?"
- **AI answer:** a trigger that copies the old note text into `medical_note_versions`. The AI made it `SECURITY DEFINER`, so that doctors need no rights on the history table.
- **What was wrong:** `SECURITY DEFINER` runs as the table owner. So `changed_by` recorded the owner, not the doctor who edited the note. An audit trail that hides the editor has no use.
- **How we checked:** we edited a note as `dr_a`, and read the history as the owner. `changed_by` had the name of the owner.
- **Change:** the trigger now runs as the caller. Doctors get `INSERT` (but no `SELECT`) on the history table. Test again: `changed_by = dr_a` (D2 test 39).

## 5. "rescheduled" as a cancel reason hid the real cause

- **Prompt:** "so if the cancelled is marked as rescheduled for the reason, then do we still count that as cancelled?"
- **AI answer (earlier):** `cancel_reason` values that included `rescheduled`.
- **What was wrong:** a patient who moves an appointment and a doctor who is not available both became `rescheduled`. So Q6 did not show who caused the change. Also, Q6 counted the reschedules as cancellations.
- **How we checked:** we used an example with the Q6 definition: 10 cancelled appointments, 8 of them rescheduled, but only 6 really cancelled.
- **Change:** we removed `rescheduled` from the reasons. We added `rescheduled_to_id` (a link to the replacement). A reschedule keeps its real cause, and Q6 counts real cancellations and reschedules separately.

## 6. A reschedule in the patient app lost its link

- **Prompt:** "we should add both right? and also add in assumptions that we can only reschedule once"
- **AI answer:** `reschedule_appointment()`: cancel the old appointment, book the new one, then set `old.rescheduled_to_id = new id`.
- **What was wrong:** the patient app called the function. The new booking was saved, but the link was not saved. There was no error. The update policy of the patient app permitted only rows with status `booked`. After the cancel step, the old row was not visible, so the link `UPDATE` changed 0 rows. Q6 then counted the reschedule as a real cancellation.
- **How we checked:** we ran the function as the patient app role, and looked at the result: old appointment cancelled, `rescheduled_to_id` empty.
- **Change:** the policy now also permits the link on an own cancelled appointment that has no link yet. The function stops with an error (and undoes all steps) if the link `UPDATE` does not change exactly 1 row. Test again: link saved (D2 tests 75, 76).

## 7. Hidden assumptions

- **Prompts:** "base version doesn't have clinic open and close time, should it be added?", "why is there a price in appointment types and in appointments?", "any more hidden assumptions?"
- **AI answer (base):** a schema that was correct for its rules, but many rules were not written down.
- **What was wrong:** nobody wrote these assumptions:
  - one price for all clinics and doctors;
  - the payment model (there was no payments table);
  - opening hours are not stored;
  - shifts that touch at the same clinic stopped a 12:30 procedure;
  - two ways to reschedule;
  - the status was able to move back;
  - the app had the rights of reception.
- **How we checked:** we went through the schema rule by rule, and tested each case with real inserts as each role.
- **Change:** 20 assumptions in D1 (`../d1/04_assumptions.md`). Four of them are now in the schema: the shift merge `EXCLUDE`, reschedule = cancel + book + link, the status trigger, and `patient_app_role` with RLS and `free_slots()`.

## 8. Roles were able to type values that the database must set

- **Prompt:** "are there any loopholes in our schema, or is this enough to get full marks for requirements and D2?"
- **AI answer (earlier):** table-level `GRANT INSERT` on `appointments` (reception, patient app), `medical_notes` and `medical_note_versions` (doctors). The trigger set `price_thb` only when it was NULL.
- **What was wrong:** a role was able to send any column. Reception booked a 4,500 THB procedure for 0 THB, with a booking time six months in the past (this breaks Q5 and Q8). A doctor wrote a note with a false date. A doctor added a false history entry "changed by" a different doctor.
- **How we checked:** we did each attack as the real role on the old schema. All three attacks succeeded.
- **Change:** column-level `GRANT INSERT`. The roles send only the booking (patient, shift, doctor, type, start) or the note (appointment, text). Defaults and triggers set the prices, times, status and `changed_by`. An RLS policy accepts a history row only if it is the real current text of the note. Test again: all three attacks fail (D2 tests 8, 31, 41).

## 9. A migration that blocks all bookings (S12 AI pair block)

- **Prompt:** "Write a Postgres migration that adds a NOT NULL booking_channel ('app','reception') column to appointments, for a table that already has 1 million rows." (S12 AI pair block, 15 Dec 2026. Test data: 1,000,000 appointments, PostgreSQL 17, a local test copy.)
- **AI answer:** `ALTER TABLE appointments ADD COLUMN booking_channel TEXT NOT NULL`. When this failed, the AI gave a "fix": `UPDATE appointments SET booking_channel = 'reception'` and `SET NOT NULL`, in one transaction.
- **What was wrong:**
  - the first version fails on the old rows (they get NULL);
  - the "fix" gives the false value `reception` to all old rows (we do not know their channel);
  - it writes the full table again and holds an `ACCESS EXCLUSIVE` lock. No booking is possible during this time;
  - the app that runs now breaks between the two deploys.
- **How we checked:** we ran both AI versions on the copy with 1,000,000 rows. The first version failed (`column "booking_channel" contains null values`). The "fix" held the `ACCESS EXCLUSIVE` lock for 46 s, and the table grew from 187 MB to 223 MB (all rows written again). We also booked as the old app (no value: not-null violation) and as the new app (with a value: `permission denied`, because of our column-level GRANTs).
- **Change:** expand → backfill → contract (S12). Add a nullable column. Fill old rows with `unknown` in batches of 10,000. Then `SET NOT NULL` with a validated `CHECK` (no full scan). A trigger sets the channel from the role, so nobody can type a false channel (same idea as entry 8). File: `02_migration_001_booking_channel.sql`. Expand took 32 ms and contract 0.3 s on the 1,000,000-row copy. We ran it again on the v2 schema with the small seed (`busy_knob = 0.33`): it works, and all 44,732 old rows got `unknown`.

## 10. We use Simplified Technical English for all documents

- **Prompt:** "use ASD-STE100 (Simplified Technical English)" for all documents, comments and reports.
- **Reason:** ASD-STE100 is a controlled English for technical documents. It uses short sentences, active voice, one idea in each sentence and a limited set of words. Our team members are not native English speakers, and each member must explain all of the project in the defence. Text in STE is easier to read, easier to understand and easier to say aloud. It also has fewer ways to be ambiguous.
- **AI answer:** the documents of D1 and D2, and the SQL comments.
- **What was wrong:** the AI did not always follow STE:
  - "-ing" adjectives: "overlapping appointments", "treating doctors", "upcoming visits";
  - long sentences, for example one table cell with 39 words;
  - words that STE does not permit, such as "should", "could", "e.g.";
  - the SQL and DBML comments were still in informal English ("lets EXCLUDE mix", "can't be passed off").
- **How we checked:** a small Python script. It lists each sentence with more than 25 words, each "-ing" word, and each word that STE does not permit. We also read the text. For the SQL files, we compared the code without comments before and after the change (`diff`), to make sure that only the comments changed.
- **Change:** we wrote the text again ("appointments that overlap", "doctors who treat the patient", "future visits"). The script now finds 0 problems. Technical names stay as they are ("waiting time", "opening hours", "daylight saving time"). The `diff` of the SQL code is empty.

## 11. The status report found wrong numbers and false statements in v1

- **Prompt:** "according to the brief, what is done and what is left to do?"
- **AI answer:** a status report. For this, the AI ran `schema.sql`, `seed.sql`, the live demo and the migration on an empty PostgreSQL 17.
- **What was wrong in v1 (AI-written earlier):**
  - the size estimate in D1 / D5 was "60 MB each year". This did not include the medical notes (~125 MB each year). The correct estimate is ~0.3 GB each year;
  - D1 gave "~60 shifts each day", but the seed makes ~25 each day (14,188 shifts in 18 months);
  - the migration file said "schema.sql already contains the end result". This was false: `schema.sql` has no `booking_channel`;
  - the migration file referred to "D6 #9", but the AI log stopped at entry 8.
- **How we checked:** we used `grep` to find `booking_channel`. We counted the rows of the seed. We calculated the size again (`../d1/03_numbers_and_calculations.md`, section 5).
- **Change:** new numbers in D1 v2 and D5. The migration comment now says that it is an exercise. Entry 9 is now in this log.

## 12. `free_slots()` showed times in the past

- **Prompt:** "work on D1 again" (the exact definition of each question).
- **AI answer (v1):** `free_slots()` returned all free 15-minute times of a day.
- **What was wrong:** the function also returned times that are already in the past (for example, 09:00 today when it is now 14:00). D1 Q1 says "in the future". In v1, a doctor was also able to write a note on a cancelled appointment.
- **How we checked:** we added D2 tests 72 and 30 and ran them on the v1 schema. Test 72: `free_slots()` returned **30 free slots for yesterday** (expected 0). Test 30: the note on a cancelled appointment was accepted.
- **Change:** `AND g > now()` in `free_slots()`, and `a.status <> 'cancelled'` in the note insert policy. Both tests pass.

## 13. The triggers worked only with `SET search_path` (found by the D4 test)

- **Prompt:** "do all tasks until D6" (the AI wrote the D4 concurrency test with real, separate sessions).
- **AI answer (v1 schema):** trigger functions that use table names without the schema name (`appointment_types`, not `medislot.appointment_types`).
- **What was wrong:** the triggers worked only when the session had `SET search_path TO medislot`. The D2 tests and the v1 demo always set it, so nobody saw the problem. A real application that connects without this search_path gets `relation "appointment_types" does not exist` for each booking. `current_doctor_id()` had the same problem, so the RLS policies of the doctors also failed.
- **How we checked:** the first run of `../d4/04_two_session_test.sh` failed for all 20 sessions with this error. Then we wrote D2 tests 78 and 79, which run without the search_path. On the old schema, both failed.
- **Change:** `SET search_path = medislot, public` on the 3 trigger functions, `current_doctor_id()` and `current_patient_id()`. All 79 D2 tests pass. The D4 test gives the expected result (1 success, 19 errors) in 4 of 4 runs.

## 14. Mistakes in the D3 queries

- **Prompt:** "do all tasks until D6" (the 8 queries with a check for each).
- **AI answer:** `03_queries.sql`.
- **What was wrong:**
  1. Q2 sorted with `ORDER BY list DESC`. The text 'past' comes after 'future', so the past visits were first. D1 says that the future visits are first.
  2. Q6-check failed with `column reference "all_c" is ambiguous`.
  3. After we added the indexes, the no-show count changed from 3,532 to 3,533. The AI first thought that the indexes changed the result.
- **How we checked:** (1) we read the first row of the Q2 output. (2) The error message. (3) We ran all queries on the **same** data with and without the indexes: the output was the same. The real reason: we ran the seed again 1 hour later, and the seed uses `now()`, so one more past appointment became a no-show.
- **Change:** (1) `ORDER BY (a.status = 'booked' AND a.starts_at > now()) DESC`. (2) Table aliases in Q6-check. (3) No change in the queries. `04_query_results.md` says that the numbers depend on the day of the run. All 8 checks return `ok = t`.

## 15. The AI gave sources and facts that were not correct

- **Prompt:** "do all tasks until D6" (D1, D2 and D5 documents).
- **AI answer:** documents with references to the course and facts about the schema.
- **What was wrong:**
  - "DuckDB: 3 million rows in ~24 ms (HW3)". HW3 has no such number. The 3 million rows are from the S09 lab, and no course file has "24 ms";
  - "one PostgreSQL server does thousands of writes each second (S10)". The S10 slides do not say this;
  - "22 RLS policies". The schema has 20;
  - the column name `licence_no`. The real name is `license_no`.
- **How we checked:** we searched the course PDFs and notes (`pdftotext`, `grep`). We counted `CREATE POLICY` in the schema. We searched the schema for the column name.
- **Change:** we removed the false sources. The S09 lab is now the source for the 3 million rows. We corrected the count and the column name.

## 16. How do we know that the AI tests really test something?

- **Prompt:** "oki now d2". The AI decided to add automatic tests for the schema rules (`../d2/09_schema_tests.sql`).
- **AI answer:** a test script with 77 tests (now 79). Each test runs one statement as one role and compares the result with the expected result.
- **What was wrong:** (1) the first version printed one result table for each test, so DBeaver opened 77 result tabs. (2) A test that always passes proves nothing, and we did not know if the tests can fail.
- **How we checked:** "mutation" tests. (a) We removed the constraint `appointments_no_double_booking`: 5 tests failed. (b) We ran the tests on the v1 schema: 5 tests failed (tests 30, 72, 73, 78, 79; refer to entries 12 and 13).
- **Change:** all tests are now in one `DO` block, so the script shows only 2 result tables. We keep the mutation results in D2 (`../d2/01_schema_overview.md`).

## 17. The ADR was longer than the brief permits

- **Prompt:** "do all tasks until D6" (D5, the architecture decision records).
- **AI answer:** one file with the numbers and 3 ADRs (PostgreSQL alone, backups, access to the notes).
- **What was wrong:** the brief says "Architecture Decision Record (1–2 pages)". The file had ~1,500 words, which is about 3 pages. Also, the first version used 2 sources that were not correct (refer to entry 15).
- **How we checked:** we compared the file with the brief, and counted the words (`wc -w`).
- **Change:** 4 files. The required decision (ADR-1, PostgreSQL alone, with the non-relational and analytics options) is in its own file of ~470 words. ADR-2 (backups) and ADR-3 (access to the notes) are extra files.
