# D1. The 8 questions: exact definitions

This file gives one exact definition for each question. The queries in D3 must use these definitions. A second query in D3 checks each result.

## Common rules

- **Visit** = an appointment with the status `completed`.
- **Active appointment** = an appointment with a status that is not `cancelled` (`booked`, `completed` or `no_show`).
- **Real cancellation** = a cancelled appointment without a replacement (`rescheduled_to_id IS NULL`).
- **Reschedule** = a cancelled appointment with a replacement (`rescheduled_to_id IS NOT NULL`).
- **Bangkok time:** all days, months, weekdays and hours use `AT TIME ZONE 'Asia/Bangkok'`. Do not group by UTC. Example: a payment at 01:30 Bangkok time on 1 March is on 28 February in UTC.
- **Rates:** use decimal division (`numeric`), not integer division. Show the counts next to each rate.
- **"Now"** is the time when the query runs (`now()`).

## Q1. Free slots for a doctor on a day

| Item | Definition |
|---|---|
| Inputs | Doctor, Bangkok date, appointment type |
| Output | One row for each free start time (Bangkok time), and the clinic of the shift |
| A start time is free when | All 4 conditions are true: |
| Condition 1 | The start time is on a 15-minute mark. |
| Condition 2 | The full appointment (start + type duration) is inside one shift of the doctor. |
| Condition 3 | The appointment does not overlap an active appointment of the doctor. |
| Condition 4 | The start time is in the future. |
| Edge cases | A cancelled appointment does not block a slot. A 60-minute procedure needs 4 free 15-minute blocks in sequence. A day with 2 shifts at 2 clinics gives slots at both clinics. A day without shifts gives 0 rows |
| Not included | Overlaps with the patient's own other appointments. The booking itself checks this (business rule 2) |
| Who asks | Patient app, receptionist (through the `free_slots()` function) |

## Q2. A patient's future and past visits

| Item | Definition |
|---|---|
| Input | Patient |
| Output | Two lists. Columns: start (Bangkok time), clinic, doctor, type, status, price |
| Future | Status `booked` and start after now. Sort from the nearest to the farthest |
| Past | Start at or before now, all statuses. Sort from the newest to the oldest |
| Edge cases | A future appointment that was cancelled is in neither list. An appointment that started but is not marked yet stays `booked` and shows in the past list |
| Who asks | Patient app (own rows only), receptionist, doctor |

## Q3. No-show rate for each doctor and month

| Item | Definition |
|---|---|
| Input | Optional: a range of months |
| Output | Doctor, Bangkok month of the start, completed count, no-show count, no-show rate (%) |
| Formula | no_show ÷ (completed + no_show) |
| Not included | Cancelled appointments. Appointments that are still `booked` |
| Edge cases | A month where the doctor has 0 completed and 0 no-shows is not shown (no division by 0). A doctor who joined during the year has fewer months |
| Who asks | Manager / analyst |

## Q4. Busiest clinic hours

| Item | Definition |
|---|---|
| Input | A period. Default: the last 12 full weeks |
| Output | Clinic, Bangkok weekday, Bangkok hour (08–19), number of active appointments that start in that hour, average for each week, rank in the clinic |
| Counted | Active appointments (booked, completed, no-show). A no-show also used the doctor's time |
| Rule | An appointment counts in the hour when it starts. A procedure at 10:30–11:30 counts only in hour 10 |
| Who asks | Manager / analyst |

## Q5. Revenue for each clinic in THB

| Item | Definition |
|---|---|
| Input | Optional: a range of months |
| Output | Clinic, Bangkok month of the payment, paid total, refunded total, net revenue (paid − refunded) |
| Counted | Payment rows with status `paid` or `refunded` |
| Not included | Failed payment attempts. Completed visits without a paid row (unpaid) |
| Clinic | The clinic of the appointment's shift |
| Edge cases | A refund counts in the month of the refund, not in the month of the payment. Old appointments keep their old price |
| Who asks | Manager / analyst |

## Q6. Doctors with the most cancelled appointments

| Item | Definition |
|---|---|
| Input | A period (by the start of the appointment). Default: the last 12 months |
| Output | Doctor, real cancellations, of which `patient_request` / `doctor_unavailable` / `other`, reschedules, all cancelled, cancelled share of all appointments (%) |
| Sort | By real cancellations, from the highest. Show the top 10 |
| Rule | A reschedule is not a real cancellation. It is shown in its own column |
| Who asks | Manager / analyst |

## Q7. Patients with no visit in the last 12 months

| Item | Definition |
|---|---|
| Input | None |
| Output | Patient, phone, registration date, date of the last visit (empty if no visit), days since the last visit |
| Included | Patients who registered more than 12 months ago and have no completed appointment that started in the last 12 months. This includes patients with no visit at all |
| Not included | Patients who registered in the last 12 months |
| Edge cases | A patient with only no-shows or cancellations in the last 12 months is included. A patient with a future booking is included (no visit yet). The query must use `LEFT JOIN` or `NOT EXISTS`, so patients without appointments are found |
| Who asks | Receptionist (to call the patients). The analyst sees only the count, because the analyst cannot read names or phones |

## Q8. Average waiting time between booking and visit

| Item | Definition |
|---|---|
| Input | Optional: a period (by the start of the appointment) |
| Output | In total and for each type: number of visits, average wait (days), median wait (days), share of walk-ins (%) |
| Formula | waiting time = the start of the visit (`starts_at`) − the time when the appointment was booked (`booked_at`) |
| Counted | Completed visits only (status `completed`). Cancelled appointments, no-shows and future bookings are not counted |
| Edge cases | A walk-in (booked less than 30 minutes before the start) has a wait of about 0. For a reschedule, the wait starts at the booking of the new appointment |
| Who asks | Manager / analyst |
