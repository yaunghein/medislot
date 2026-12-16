# D1. Numbers and calculations

This file shows how we calculated each number in `01_requirements.md`. It also shows which design decision each number controls. All numbers are estimates. `04_assumptions.md` gives the assumptions.

## 1. Start values

| Value | Number | Source |
|---|---|---|
| Clinics | 6 | Brief |
| Doctors | ~30 | Assumption: ~5 for each clinic |
| Patients | ~20,000, plus ~5,000 new patients each year (~15 each day) | Assumption |
| Opening hours | 08:00–20:00, 7 days a week (12 hours each day) | Assumption |
| Appointment types | 15 / 30 / 60 min | Brief |
| Mix of types | 60% consultation, 30% check-up, 10% procedure | Assumption |
| Outcome of appointments | ~82% completed, ~8% no-show, ~9% cancelled, ~1% not marked yet | Assumption (the D3 seed data uses the same mix) |

## 2. Rows per day

Clinics are less busy at weekends (`04_assumptions.md`). So we calculate a weekday and a weekend day separately. One week = 5 weekdays + 2 weekend days.

| Table | Calculation | Rows each weekday | Rows each weekend day | Rows each year |
|---|---|---|---|---|
| `appointments` (main table) | Assumption: ~400 each weekday, ~80 each weekend day. 400 × 5 + 80 × 2 = ~2,200 each week × 52 | ~400 | ~80 | ~115,000 |
| `shifts` | ~25 doctors work each weekday, some with 2 shifts. Few shifts at weekends | ~30 | ~8 | ~9,000 |
| `payments` | 82% of the appointments are paid, + ~3% failed attempts, + ~1% refunds | ~345 | ~70 | ~100,000 |
| `medical_notes` | ~1 note for each completed visit | ~330 | ~65 | ~95,000 |
| `medical_note_versions` | ~4% of notes are edited | ~15 | ~3 | ~4,000 |
| `patients` | New registrations | ~15 | ~15 | ~5,000 |

**Check against capacity (a weekday):** 400 appointments ÷ ~25 doctors at work = ~16 appointments for each doctor each day. The average length is 0.6 × 15 + 0.3 × 30 + 0.1 × 60 = 24 minutes. 16 × 24 = 384 minutes = 6.4 hours of an 8-hour shift. This is ~80% of the doctor's time. The number is high but possible for a busy private clinic.

## 3. Peak writes and reads

Assumption: the busiest hour (Monday 08:00–09:00) has 15% of the day's activity. A weekday has the most activity, so we use a weekday (~400 appointments).

| Operation | Each weekday | Busiest hour | Each second (peak) |
|---|---|---|---|
| New bookings (`INSERT appointments`) | ~400 | 0.15 × 400 = **~60** | 60 ÷ 3,600 = **~0.02** |
| All writes (bookings, status changes, payments, notes, shifts) | ~400 + 400 + 345 + 345 + 30 = ~1,520 | ~230 | ~0.06 |
| Free-slot lookups (Q1) | ~10 for each booking = ~4,000 | **~600** | **~0.2** |
| Patient visit lists (Q2) | ~2 for each appointment = ~800 | ~120 | ~0.03 |
| Doctors read notes | ~1 for each appointment = ~400 | ~60 | ~0.02 |
| Reports (Q3–Q8) | ~50 | ~10 | < 0.01 |

**Check:** change each rate back to one hour and compare it with the day. 0.02 bookings each second × 3,600 = 72 bookings in one hour. This is 18% of 400, which agrees with the 15% assumption. In D6 entry 1, the AI gave "2 bookings each second". That is 7,200 bookings in one hour, or 18 days of bookings. We found the error with this check.

**What this controls:** one PostgreSQL server can usually do thousands of simple writes each second. We need ~0.06. So we do not need a queue, a cache or a second database (D5 ADR-1).

## 4. Contention on the critical write

- At the peak, ~60 bookings go to ~25 doctors in one hour. Two patients can select the same doctor and the same slot at the same time, for example the first free slot on a Monday morning.
- The probability is low, but the cost is high: two patients come for one 15-minute slot.
- **What this controls:** the database must stop the second booking. An application check is not sufficient, because two sessions can both see the slot as free (D4: the `EXCLUDE` constraint).

## 5. Size

| Table | Calculation | Each year |
|---|---|---|
| `appointments` | 115,000 × ~200 bytes × 2 (indexes) | ~45 MB |
| `medical_notes` + versions | ~100,000 × ~1 KB (free text) | ~100 MB |
| `payments` | 100,000 × ~100 bytes × 2 (indexes) | ~20 MB |
| Other tables | patients, shifts, clinics, doctors | ~10 MB |
| Total (+ ~30% for PostgreSQL overhead) | ~175 MB × 1.3 | **~0.25 GB** |

After 5 years: **~1.2 GB**. This size fits in memory on a small server.

**What this controls:** no partitions and no archive store. A full restore takes minutes (D5 ADR-2).

## 6. Response time

| Operation | Target (95% of calls) | Reason |
|---|---|---|
| Free slots (Q1) | < 200 ms | The patient waits in the app or at the desk |
| Booking (`INSERT`) | < 500 ms | Includes the constraint and trigger checks |
| Patient visit list (Q2) | < 200 ms | The patient waits in the app |
| Reports (Q3–Q8) | < 5 s | A manager runs them a few times each day |

**What this controls:** Q1 and Q2 are the 2 most important queries. They get indexes and `EXPLAIN ANALYZE` before and after (D3).

## 7. Freshness

| Data | How fresh | Reason |
|---|---|---|
| Free slots, bookings | Real time (0 s) | Old slot data shows a booked slot as free |
| Patient visit list | Real time | The patient must see a new booking at once |
| Reports (Q3–Q8) | Next day | Managers plan by week and month |

**What this controls:** no cache and no copy of slot data outside PostgreSQL (D5 ADR-1). The reports can run on the main database, because they are few.

## 8. Data loss and downtime

| Number | Value | Effect |
|---|---|---|
| RPO (data we can lose) | ≤ 5 minutes | At the peak, ~1 booking each minute, so ≤ ~5 bookings. Staff enter them again from the confirmation messages |
| RTO (time we can be down) | ≤ 1 hour during opening hours | ~60 bookings on paper in the busiest hour, ~10 for each clinic |

**What this controls:** a nightly base backup and a WAL archive every 5 minutes (D5 ADR-2).

## 9. Seed data compared to the real system

The D3 seed data has ~400 appointments each weekday and ~80 each weekend day (~180,000 rows in 18 months). This is the same as D1. It is much more than the minimum of 1,000 rows in the brief. So the D3 queries and the `EXPLAIN` plans run on data of the real size. The value `busy_knob = 2.6` in `../d3/02_seed.sql` controls the size.

## 10. When we must look at the design again

| Change | Limit | Possible action |
|---|---|---|
| Free-slot lookups | > 1,000 each second | Add a cache |
| Reports make bookings slow | Booking > 500 ms at the peak | Add a read replica or a nightly analytics copy |
| Bookings | ~15 × the current number, or bookings at night | Add a hot standby |
