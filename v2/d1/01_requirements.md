# D1. Requirements: MediSlot

**Case 1.** MediSlot is a network of 6 private clinics in Bangkok. Patients book appointments with doctors. Doctors work shifts at different clinics. One PostgreSQL database keeps all the data.

- Money is in Thai baht (THB).
- The database keeps all times in UTC (`timestamptz`). Reports show Bangkok time (UTC+7, no daylight saving time).
- Clinics open from 08:00 to 20:00, 7 days a week.

Read the D1 files in this order:

1. `01_requirements.md` (this file): the 1–2 page summary.
2. `02_question_definitions.md`: the exact definition of each of the 8 questions.
3. `03_numbers_and_calculations.md`: how we calculated each number, and which design decision it controls.
4. `04_assumptions.md`: all the assumptions.

## 1. Users and actions

| User | Actions |
|---|---|
| **Patient** (through the app) | Books, cancels and reschedules own appointments. Sees own future and past visits. Reads own medical notes. |
| **Receptionist** | Registers patients. Books, cancels and reschedules appointments. Marks no-shows. Records payments and refunds. Calls inactive patients (Q7). |
| **Doctor** | Works shifts at one or more clinics. Marks own appointments as completed or no-show. Writes and edits own medical notes. Reads the notes of patients that the doctor treats. |
| **Head doctor** (1 for each clinic) | Does all the doctor actions. Also reads all the notes of appointments at own clinic. Does not edit the notes of other doctors. |
| **Manager / analyst** | Reads reports (Q3–Q6, Q8). Does not see patient names, contact data or medical notes. |
| **Administrator** (database owner) | Adds clinics, doctors, shifts and prices. Makes a database role for each new doctor. |

## 2. Data we must store

| Thing | Key facts |
|---|---|
| Clinic | Name, district, head doctor |
| Doctor | Name, specialty, licence number, database login |
| Patient | Name, phone (E.164, for example `+66812345678`), email (optional), date of birth, registration time |
| Appointment type | Consultation 15 min / 800 THB, check-up 30 min / 1,500 THB, procedure 60 min / 4,500 THB |
| Shift | Doctor, clinic, start, end |
| Appointment | Patient, doctor, shift, type, start, end, price at booking, booking time, status, cancel time, cancel reason, replacement appointment |
| Medical note | Free text for one appointment, write time, edit history (old text, edit time, editor) |
| Payment | Appointment, method (cash / card / QR / insurance), amount in THB, status (paid / failed / refunded), time |

**Personal data:** `patients` (personal data) and `medical_notes` (health data). Thailand's PDPA classifies health data as sensitive personal data.

## 3. The 8 questions

The full definitions (inputs, outputs, edge cases) are in `02_question_definitions.md`.

1. **Free slots:** at which 15-minute start times can a doctor take an appointment of a given type on a given Bangkok day?
2. **Patient visits:** which future appointments and which past appointments does a patient have?
3. **No-show rate:** for each doctor and each Bangkok month, what is no-shows ÷ (completed + no-shows)?
4. **Busiest hours:** for each clinic, how many appointments start in each Bangkok weekday and hour?
5. **Revenue:** for each clinic and each Bangkok month of payment, what is paid minus refunded, in THB?
6. **Cancellations:** which doctors have the most cancelled appointments, with each cause shown?
7. **Inactive patients:** which patients registered more than 12 months ago, and have no completed visit in the last 12 months?
8. **Waiting time:** what is the average time between booking and visit, in total and for each appointment type?

## 4. Business rules (these must always be true)

1. **A doctor is never double-booked. If two patients book times that overlap at the same moment, exactly one booking succeeds.** (critical write)
2. A patient is never in two appointments that overlap.
3. An appointment is fully inside one shift of its doctor. It starts on a 15-minute mark.
4. A doctor never works two shifts that overlap.
5. The status moves only forward: booked → cancelled (before the start), or booked → completed / no-show (after the start).
6. A reschedule cancels the old appointment with its real cause, and links it to the new appointment.
7. Each clinic has exactly one head doctor.
8. Only the doctors who treat the patient, the clinic's head doctor and the patient can read a note. Only the author can edit a note.
9. Only completed visits are charged, at the booked price. An appointment is paid one time at most and refunded one time at most.
10. Nobody deletes data.

## 5. Non-functional needs

The calculations are in `03_numbers_and_calculations.md`.

| Need | Number | It controls |
|---|---|---|
| Rows per day (main table) | ~400 appointments each weekday, ~80 each weekend day (~115,000 each year) | One PostgreSQL server is enough (D5 ADR-1) |
| Size | ~0.25 GB each year, ~1.2 GB after 5 years | No partitions, no archive store |
| Peak writes | ~60 bookings in the busiest hour (Mon 08:00–09:00), ≈ 0.02 per second | No queue. The `EXCLUDE` constraint is sufficient (D4) |
| Peak reads | ~600 free-slot lookups in the busiest hour, ≈ 0.2 per second | No cache. Indexes for Q1 and Q2 (D3) |
| Response time (95% of calls) | Free slots < 200 ms; booking < 500 ms; reports < 5 s | Indexes, `EXPLAIN ANALYZE` (D3) |
| Freshness | Free slots and bookings: real time (0 s). Reports: next day | No copy of slot data outside PostgreSQL |
| Data loss and downtime | Lose 5 minutes of data at most (RPO). Recover in 1 hour at most (RTO) | Base backup + WAL archive (D5 ADR-2) |
| Retention | Keep all data for 5 years at minimum. Delete nothing | No role has `DELETE` (D2) |

**What must never happen:**

- Two patients are booked into the same doctor's time.
- A person reads a note, but the person is not a doctor who treats the patient, the head doctor or the patient.
- A person who is not the author edits a note.
- A visit is charged two times, or at a different price.
- Data is deleted.
