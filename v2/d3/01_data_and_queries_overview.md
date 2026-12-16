# D3. Data and queries: overview

This folder contains the test data, the 8 queries with their results and checks, and the indexes with the plans before and after.

Read the D3 files in this order:

| File | Content |
|---|---|
| `01_data_and_queries_overview.md` | This file: how to run the files, and what the data contains |
| `02_seed.sql` | The seed script. It makes ~180,000 appointments |
| `03_queries.sql` | The 8 questions. Each question has an answer query and a check query |
| `04_query_results.md` | The results, the checks and a hand check for each question |
| `05_query_results.txt` | The full output of `03_queries.sql` |
| `06_indexes.sql` | The 3 performance indexes, with the reason for each index |
| `07_explain_before_after.md` | `EXPLAIN ANALYZE` for Q1 and Q2, before and after the indexes, and the trade-offs |
| `08_explain_plans.txt` | The full plans |

## 1. How to run

1. Run `../d2/04_schema.sql` (it makes the empty schema).
2. Run `02_seed.sql` as the owner (`postgres`). It takes about 2 minutes.
3. Run `06_indexes.sql`.
4. Run `03_queries.sql`. Each check query must return `ok = t`.

You can run `02_seed.sql` again at any time. It empties the tables first.

**Important:** the seed uses dates that are relative to the day of the run. So the numbers change from day to day. Two runs on the same day give the same data. Our results are from 16 Dec 2026.

## 2. What the seed makes

| Table | Rows | Notes |
|---|---|---|
| `clinics` | 6 | Sukhumvit, Silom, Ari, Ratchada, Bang Na, Thonburi. Each head doctor is a doctor of that clinic |
| `doctors` | 31 | Each doctor has a database role (`dr_somchai_r`, ...) |
| `patients` | 9,000 | Thai and foreign names, E.164 phones, ~35% without email |
| `shifts` | 14,200 | 18 months in the past to 30 days in the future |
| `appointments` | **182,147** | The main event table. The brief requires 1,000 rows at minimum |
| `payments` | ~153,100 | Paid, failed attempts, refunds |
| `medical_notes` | ~138,300 | ~5,500 notes have an edit history |

Status of the appointments: 148,881 completed, 14,421 no-show, 16,455 cancelled, 2,278 booked in the future.

## 3. The data is realistic and varied

The seed makes a scenario for each question. The last query of `02_seed.sql` shows the number of each scenario.

| Question | Scenarios in the data |
|---|---|
| Q1 | The next days are partly booked. Days that are near are more full. Cancelled slots are free again |
| Q2 | Future appointments, and past appointments with all statuses |
| Q3 | The no-show rate is different for each clinic and doctor. One doctor joined 8 months ago, one left 2.5 months ago, one starts next week |
| Q4 | Monday is the busiest day. Few appointments on Sunday. On weekdays the doctors are nearly full, so the busiest hours are when 2 shifts overlap (12:00–16:00) |
| Q5 | Prices went up ~11 months ago. Old bookings keep the old price (700 / 1,300 / 4,000 THB). Failed card attempts. Refunds, some in a later month. Insurance pays at night, so 480 payments are in a different month in UTC |
| Q6 | 3 cancel reasons. Sick days cancel all appointments of a doctor on that day. ~5,460 reschedules, with chains A → B → C |
| Q7 | Patients who never booked (old and new). Patients who stopped their visits. Patients with only no-shows or cancellations in the last 12 months |
| Q8 | Walk-ins (~0 wait), same day, days before, procedures planned weeks before |

The seed obeys all rules of the schema. It inserts each appointment as `booked`, and then changes the status with an `UPDATE`. So all triggers and constraints check the seed data.

## 4. Size of the seed compared to D1

D1 gives ~400 appointments each weekday. The seed makes ~425 each weekday (~385 that are not cancelled) and ~80 each weekend day, as in D1 (`busy_knob = 2.6` in section 0 of `02_seed.sql`). The shifts are 8 hours, so at this value the doctors are nearly full on weekdays. A larger value adds very few appointments. With `busy_knob = 0.33` the seed makes ~45,000 appointments in ~20 seconds. `07_explain_before_after.md` uses this small seed to show how the time changes with the size.
