# D3. EXPLAIN ANALYZE before and after the indexes

## 1. The 2 most important queries

D1 gives the reasons:

- **Q1 (free slots)** is the most frequent read: ~600 calls in the busiest hour. A patient waits for the result. Target: < 200 ms.
- **Q2 (patient visits)** runs for each patient in the app and at the desk. Target: < 200 ms.

The reports (Q3–Q8) run a few times each day, and next-day data is sufficient for them. So they do not get special indexes (refer to section 5).

## 2. Method

- PostgreSQL 17, on a laptop. All data was in memory (`shared hit`). Run on 16 Dec 2026.
- `EXPLAIN (ANALYZE, BUFFERS)` for each query. We ran each query 6 times in one session. The first run is a warm-up (the first call in a new session takes ~2 ms more). We used the median of the other 5 runs.
- Q1 runs inside the function `free_slots()`, and `EXPLAIN` cannot show the plan inside a function. So we ran the SQL of the function directly, with the same parameters (doctor 7, the day after tomorrow, consultation).
- We tested 2 data sizes:
  - **seed:** 182,147 appointments (`busy_knob = 2.6`, ~400 each weekday, as in D1),
  - **small seed:** 44,738 appointments (`busy_knob = 0.33`, ~100 each weekday), to show how the time changes with the size.
- The full plans are in `08_explain_plans.txt`.

## 3. Results

| Query | Data | Before: plan | Before: time | After: plan | After: time | Buffers before → after |
|---|---|---|---|---|---|---|
| Q1 | seed | Bitmap scan of all 542 shifts of the doctor, 541 removed by the filter | 0.83 ms | Index scan `shifts_doctor_bangkok_day_idx`, 1 row | 0.40 ms | 232 → 117 |
| Q1 | small seed | Same: 542 shifts, 541 removed | 0.81 ms | Index scan, 1 row | 0.42 ms | 236 → 122 |
| Q2 | seed | **Parallel seq scan** of 182,147 appointments, 182,115 removed | 10.69 ms | Bitmap index scan `appointments_patient_starts_idx`, 32 rows | **0.12 ms** | 4,970 → 139 |
| Q2 | small seed | **Seq scan** of 44,738 appointments, 44,731 removed | 3.10 ms | Bitmap index scan, 7 rows | **0.07 ms** | 1,205 → 39 |

### Q2: the important result

- Before: PostgreSQL reads **all** appointments to find the rows of one patient. The time increases with the size of the table: 3.1 ms → 10.7 ms for 4 times more rows.
- After: PostgreSQL reads only the rows of the patient. The time stays near 0.1 ms at both sizes.
- After 5 years at the D1 rate (~575,000 appointments), the sequential scan takes ~35 ms or more for each call. The index scan stays below 1 ms.

### Q1: already fast before the new index

- The `EXCLUDE` constraints already made 2 GiST indexes:
  - `shifts_no_overlap` on `(doctor_id, time range)`: Q1 uses it to find the shifts of the doctor.
  - `appointments_no_double_booking` on `(doctor_id, time range)`: Q1 uses it to find the appointments that overlap each slot (32 index lookups).
- So Q1 was fast before the new index. The problem was that it read all 542 shifts of the doctor (18 months) and removed 541 of them.
- The new index uses the same expression as the function: `(starts_at AT TIME ZONE 'Asia/Bangkok')::date`. Now PostgreSQL reads only the shift of that day. The number of shifts of the doctor increases each month, so this index keeps Q1 fast in the future.
- The time saved is small today (~0.4 ms), because the shifts table is small and in memory.

## 4. Trade-offs

| Cost | Value | Effect for MediSlot |
|---|---|---|
| Disk space | `appointments_patient_starts_idx` 5.5 MB, `shifts_doctor_bangkok_day_idx` 0.3 MB, `medical_notes_appointment_idx` 3.0 MB. The `appointments` table is 95 MB with all its indexes | Small (~6% for the new index on `appointments`) |
| Slower writes | Each insert into `appointments` now updates 5 indexes instead of 4 | D1: ~0.02 bookings each second at the peak. The extra time for each insert is a few microseconds. No effect |
| Maintenance | PostgreSQL updates the indexes automatically. `ANALYZE` must run after big data loads (the seed). Autovacuum does this | No extra work |
| Planner choice | For a patient with very many appointments, PostgreSQL can still select a sequential scan. This is correct, because then the scan is faster | No effect |

**Decision:** we keep all 3 indexes. Their cost is small, and the 2 most frequent reads become faster, or stay fast when the data grows.

## 5. Indexes that we did not add

| Index | Reason |
|---|---|
| `appointments (starts_at)` for Q3, Q4, Q6, Q8 | The reports read most rows of a period. A sequential scan is fast for this. D1: reports run a few times each day, target < 5 s |
| `payments (paid_at)` for Q5 | Q5 reads all payments |
| `appointments (status)` | Only 4 values. An index does not help |
| A separate analytics database | Refer to D5 ADR-1. At our size, PostgreSQL alone is sufficient |
