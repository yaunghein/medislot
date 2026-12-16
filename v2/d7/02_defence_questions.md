# D7. Questions for the defence: practice list

Each member can get a question about **each part** of the project. Practise these answers aloud. Each answer is short. The file in brackets has the details.

## Requirements (D1)

1. **How did you get 0.02 writes each second?**
   400 bookings each weekday (the busiest hour is on a weekday). The busiest hour has 15% of them = 60 bookings. 60 ÷ 3,600 seconds = 0.017 ≈ 0.02. (`d1/03`)
2. **What must never happen?**
   Two patients in the same time of one doctor. A note read by the wrong person. A note edited by a person who is not the author. A visit charged two times. Deleted data. (`d1/01`)
3. **What is a "real cancellation"?**
   A cancelled appointment without a replacement. A reschedule is cancelled too, but it has `rescheduled_to_id`. We count it separately. (`d1/02`)

## Schema (D2)

4. **Why is the clinic not in `appointments`?**
   The clinic comes from the shift: `appointment → shift → clinic`. A copy is a transitive dependency, and it can be different from the shift. (`d2/07`)
5. **Why do you keep `doctor_id` in `appointments`? It is in the shift.**
   The `EXCLUDE` constraint can use only columns of the same row. A composite foreign key `(shift_id, doctor_id)` keeps the copy correct. (`d2/07`)
6. **Why `price_thb` in `appointments` and in `appointment_types`?**
   `appointment_types` has the current list price. `appointments` has the price at the time of the booking. Prices change, and old bookings keep their price. Same idea as `unit_price` in S03.
7. **Why a trigger and not a CHECK for "inside the shift"?**
   A CHECK sees only one row. The shift is in a different table. (`d2/05`)
8. **Why TEXT and not VARCHAR(50)?**
   Same storage and speed in PostgreSQL. A limit of 50 is not a business rule, and it can stop a long Thai name. Real rules are CHECKs. (`d2/05`)
9. **Why `NUMERIC` for money and `TIMESTAMPTZ` for time?**
   Float gives small errors in sums. `TIMESTAMPTZ` keeps UTC, and we show Bangkok time in the queries.
10. **What is `ON DELETE RESTRICT`, and why everywhere?**
    PostgreSQL does not delete a parent row while child rows exist. Medical history must never disappear.

## Queries and performance (D3)

11. **How do you know that your query results are correct?**
    Each question has a check query with a different method. All 8 return `ok = t`. We also checked by hand, for example Q1: 32 possible times − 15 blocked = 17 free slots. (`d3/04`)
12. **Why `LEFT JOIN` in Q7?**
    Patients without appointments have no row in `appointments`. An `INNER JOIN` loses them: 293 patients in our data.
13. **Why Bangkok time in GROUP BY?**
    A payment at 01:30 on 1 March in Bangkok is on 28 February in UTC. 480 payments are in a different month in UTC.
14. **Why did Q1 not get faster with the new index?**
    The `EXCLUDE` constraint already made a GiST index, and Q1 used it. The new index stops the scan of all 542 shifts of the doctor. The gain is small now, but the number of shifts grows each month. (`d3/07`)
15. **What does an index cost?**
    Disk space (~9 MB) and a little time for each insert. We have 0.02 inserts each second, so the cost is very small.
16. **Why no index for the reports?**
    Reports read most rows of a period. A sequential scan is fast for this. The slowest report takes ~150 ms (target < 5 s).

## Critical write (D4)

17. **What happens when two sessions book the same slot?**
    The second session waits. If the first commits, the second gets error `23P01`. If the first rolls back, the second succeeds. (`d4/01`)
18. **Why not check first, then insert?**
    Both sessions see "free" before one of them inserts. Our test 5 gave 2 bookings for one slot.
19. **Why not `SERIALIZABLE`?**
    It works (our test 6), but each caller must catch the error and retry, and each code path must use it. The constraint protects each path.
20. **Why GiST and `btree_gist`?**
    A B-tree finds equal values. GiST finds ranges that overlap. `btree_gist` lets `=` on an integer and `&&` on a range be in one index.
21. **Why `[start, end)`?**
    The end is not included, so 10:00–11:00 and 11:00–11:15 can follow each other.

## Architecture and security (D5, twist)

22. **Why no Redis?**
    0.2 lookups each second, and Q1 takes ~1 ms. A cache can show a booked slot as free. Revisit at ~1,000 lookups each second. (`d5/02`)
23. **Why no DuckDB?**
    ~115,000 rows each year. The slowest report takes ~150 ms. A copy for analytics is a copy of patient data outside RLS.
24. **How does the database know which doctor is logged in?**
    Each doctor has a PostgreSQL role. `current_doctor_id()` finds the doctor where `db_user = current_user`. PostgreSQL sets `current_user` at login. (`d2/08`)
25. **Who can read a note?**
    Doctors who treat the patient, the head doctor of the clinic, and the patient (through the app). Only the author edits it.
26. **What is the weak point of RLS?**
    The owner and superusers ignore it. Nobody uses the owner account for daily work. Backups also contain all notes.
27. **What are RPO and RTO for you?**
    RPO ≤ 5 minutes (~5 bookings). RTO ≤ 1 hour. Nightly base backup + WAL every 5 minutes. (`d5/03`)

## AI use (D6)

28. **Give one AI mistake that you found.**
    The AI-written triggers worked only with `SET search_path TO medislot`. Our D4 concurrency test connects as a real application, and all 20 sessions failed. We fixed it and added 2 tests. (`d6/01`, entry 13)
29. **How do you know that your tests are not always green?**
    We removed the double-booking constraint: 5 tests failed. We ran the tests on the old schema: 5 tests failed.
30. **Why is your text in Simplified Technical English?**
    Short sentences and simple words are easy to read and to say aloud. Each member must explain all of the project. (`d6/01`, entry 10)
