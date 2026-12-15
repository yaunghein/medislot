# D3. EXPLAIN ANALYZE before and after the indexes

## 1. The 2 most important queries

D1 gives the reasons:

- **Q1 (free slots)** is the most frequent read: ~600 calls in the busiest hour. A patient waits for the result. Target: < 200 ms.
- **Q2 (patient visits)** runs for each patient in the app and at the desk. Target: < 200 ms.

The reports (Q3–Q8) run a few times each day, and next-day data is sufficient for them. So they do not get special indexes (refer to section 5).

## 2. Method

- PostgreSQL 17, on a laptop. All data was in memory (`shared hit`).
- `EXPLAIN (ANALYZE, BUFFERS)` for each query. We ran each query 5 times and used the median time.
- Q1 runs inside the function `free_slots()`, and `EXPLAIN` cannot show the plan inside a function. So we ran the SQL of the function directly, with the same parameters (doctor 7, the day after tomorrow, consultation).
- We tested 2 data sizes:
  - **seed:** 44,732 appointments (~80 each day),
  - **5× seed:** 155,551 appointments (`busy_knob = 1.65`, near the D1 rate).
- The full plans are in `08_explain_plans.txt`.

## 3. Results

| Query | Data | Before: plan | Before: time | After: plan | After: time | Buffers before → after |
|---|---|---|---|---|---|---|
| Q1 | seed | Bitmap scan of all 541 shifts of the doctor, 539 removed by the filter | 1.82 ms | Index scan `shifts_doctor_bangkok_day_idx`, 2 rows | 1.44 ms | 362 → 277 |
| Q1 | 5× seed | Same: 541 shifts, 539 removed | 1.80 ms | Index scan, 2 rows | 1.26 ms | 280 → 191 |
| Q2 | seed | **Seq scan** of 44,732 appointments, 44,722 removed | 3.57 ms | Bitmap index scan `appointments_patient_starts_idx`, 10 rows | **0.12 ms** | 1,201 → 46 |
| Q2 | 5× seed | **Parallel seq scan** of 155,551 appointments | 8.70 ms | Bitmap index scan, 25 rows | **0.22 ms** | 4,215 → 106 |

### Q2: the important result

- Before: PostgreSQL reads **all** appointments to find the 10 rows of one patient. The time increases with the size of the table: 3.6 ms → 8.7 ms for 3.5 times more rows.
- After: PostgreSQL reads only the rows of the patient. The time stays near 0.1–0.2 ms at both sizes.
- After 5 years at the D1 rate (~750,000 appointments), the sequential scan takes ~40 ms or more for each call. The index scan stays below 1 ms.

### Q1: already fast before the new index

- The `EXCLUDE` constraints already made 2 GiST indexes:
  - `shifts_no_overlap` on `(doctor_id, time range)`: Q1 uses it to find the shifts of the doctor.
  - `appointments_no_double_booking` on `(doctor_id, time range)`: Q1 uses it to find the appointments that overlap each slot (40 index lookups).
- So Q1 was fast before the new index. The problem was that it read all 541 shifts of the doctor (18 months) and removed 539 of them.
- The new index uses the same expression as the function: `(starts_at AT TIME ZONE 'Asia/Bangkok')::date`. Now PostgreSQL reads only the 2 shifts of that day. The number of shifts of the doctor increases each month, so this index keeps Q1 fast in the future.
- The time saved is small today (~0.4 ms), because the data is small and in memory.

## 4. Trade-offs

| Cost | Value | Effect for MediSlot |
|---|---|---|
| Disk space | `appointments_patient_starts_idx` 1.4 MB, `shifts_doctor_bangkok_day_idx` 0.3 MB, `medical_notes_appointment_idx` 0.8 MB. The `appointments` table is 22 MB with all its indexes | Small (~10%) |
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
