# D4. The critical write: no double booking

**The case:** two patients book the same doctor's slot at the same moment. Exactly one booking must succeed.

Read the D4 files in this order:

| File | Content |
|---|---|
| `01_critical_write.md` | This file: the solution, the options, and the test results |
| `02_critical_write.sql` | The critical write (one `INSERT`), with the error codes for the application |
| `03_two_session_live_demo.sql` | The two-session test, step by step, for the live demo in DBeaver: two patients (4208 and 204) book the same slot in the patient app |
| `04_two_session_test.sh` | The automatic test: 6 tests with real, separate database sessions at the same time |
| `05_test_output.txt` | The output of the automatic test |

## 1. The solution

The critical write is **one `INSERT` statement**. The rule is a constraint in the schema:

```sql
CONSTRAINT appointments_no_double_booking
  EXCLUDE USING gist (doctor_id WITH =, tstzrange(starts_at, ends_at) WITH &&)
  WHERE (status <> 'cancelled')
```

The constraint means: two active appointments of the same doctor (`=`) must not have time ranges that overlap (`&&`).

**What occurs when two sessions book at the same time:**

1. Session A inserts the booking. The GiST index of the constraint gets the new row.
2. Session B inserts a booking that overlaps. PostgreSQL finds the row of A in the index. A did not commit, so **B waits**.
3. If A commits, B gets the error `23P01 exclusion_violation`. B saves nothing.
   If A rolls back, the row of A is gone. B continues, and **B succeeds**.

So exactly one booking succeeds. The application does not need a lock, a retry loop or a check before the insert. The application must only show a message for error `23P01`: "This time is no longer free."

**Why EXCLUDE and not UNIQUE:** `UNIQUE (doctor_id, starts_at)` stops 2 bookings at exactly 10:00. It does not stop a 15-minute visit at 10:15 inside a 60-minute procedure at 10:00. The two start times are different, but the visits overlap. `EXCLUDE` checks the full time range (test 3).

## 2. Options that we compared

| Option | How it works | Safe under concurrency? | Problem |
|---|---|---|---|
| 1. Check in the application, then insert | `SELECT`: is the slot free? Then `INSERT` | **No** (test 5: 2 bookings) | Both sessions see "free" before one of them inserts |
| 2. `UNIQUE (doctor_id, starts_at)` | B-tree unique index | Only for the same start time | Does not stop partial overlaps (15 / 30 / 60 minutes) |
| 3. Lock the doctor row (`SELECT ... FOR UPDATE`), then check and insert | One booking at a time for each doctor | Yes, if **all** code paths take the lock | One forgotten lock in one code path breaks the rule |
| 4. `SERIALIZABLE` isolation + check + insert | PostgreSQL finds the conflict at commit | Yes (test 6) | Each caller must catch the error and retry. All code paths must use `SERIALIZABLE` |
| **5. `EXCLUDE` constraint** | The database stops each overlap | **Yes** (tests 1–4) | Needs the `btree_gist` extension, and copies of `doctor_id` and `ends_at` in the row (D2) |

**Decision: option 5.** The rule is in the database, so no application path can forget it. It is the same idea as in S05: "let the database enforce rules (apps have bugs; constraints don't forget)".

## 3. Test results

We ran `04_two_session_test.sh` on PostgreSQL 17. Each session is a separate `psql` connection. The sessions use `reception_role`, as the real front desk does. We ran the script 4 times, and the result was the same each time.

| Test | What we did | Result |
|---|---|---|
| 1 | A books 10:00 and waits 3 s before `COMMIT`. B books 10:00, 1 s after A | B **waited** 2.0 s (from 20.704 to 22.690). A committed at 22.689. 1 ms later, B got `exclusion constraint "appointments_no_double_booking"`. **1 booking** |
| 2 | Same, but A does `ROLLBACK` | B waited, then B **succeeded**. 1 booking (patient of B) |
| 3 | A books a procedure 12:00–13:00. B books a consultation at 12:30 (partial overlap) | B waited, then failed. 1 booking |
| 4 | **20 sessions** book 14:00 at the same moment | **1 success, 19 errors** (all `appointments_no_double_booking`). 1 booking |
| 5 | Check-then-insert in a table **without** the constraint (`READ COMMITTED`) | Both sessions saw "free". **2 bookings for 1 slot** |
| 6 | Same as 5, but with `SERIALIZABLE` | B failed at commit: "could not serialize access". 1 booking |

Tests 5 and 6 use a separate test table (`d4_naive.bookings`). They show why option 1 is not safe, and why option 4 needs retries.

Extract from test 1 (`05_test_output.txt`):

```
[A]  A: inserted, not committed yet; sleep 3 s    22:36:19.682
[B]  B: start insert (A holds the slot)           22:36:20.704
[A]  A: committed                                 22:36:22.689
[B] ERROR:  conflicting key value violates exclusion constraint "appointments_no_double_booking"
[B]  B: insert finished                           22:36:22.690
 active_bookings_at_1000 = 1
```

## 4. A problem that the test found

The first run of the test failed for a different reason: `relation "appointment_types" does not exist`.

- The trigger functions used table names without the schema name. They worked only when the session had `SET search_path TO medislot`.
- The D2 tests and the v1 demo always set the search_path, so they did not find the problem. The D4 test connects as a real application does, without this search_path.
- **Fix:** each function in `../d2/04_schema.sql` now has `SET search_path = medislot, public`.
- We added D2 tests 78 and 79, which run without the search_path. They failed on the old schema and pass on the new schema.
- D6 entry 13 has the details.

## 5. Other writes that change a slot

| Write | Why it is safe |
|---|---|
| Cancel | `UPDATE status = 'cancelled'`. The constraint ignores cancelled rows, so the slot is free again |
| Reschedule | `reschedule_appointment()` locks the old row, cancels it and inserts the new row. The new row goes through the same constraint. If it fails, the function undoes all steps (D2 tests 17–21) |
| Same patient, two doctors at the same time | Second constraint `appointments_no_patient_overlap` |
| Shifts that overlap | `EXCLUDE shifts_no_overlap` |

## 6. How to run the tests

```bash
cd d4
PSQL="psql -h localhost -U postgres -d postgres" ./04_two_session_test.sh
```

The script needs only the schema (`../d2/04_schema.sql`). It makes its own test data and removes it at the end. It takes about 15 seconds.
