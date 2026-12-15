# D1. Requirements: MediSlot

6 private general-practice clinics in Bangkok. Money in THB; times stored as UTC `timestamptz`, reported in Bangkok time.

## Users and actions

- **Patient (through the app):** books, cancels and reschedules own appointments; sees own upcoming and past visits; reads own medical notes.
- **Receptionist:** registers patients; books, cancels and reschedules appointments; marks no-shows.
- **Doctor:** works shifts at different clinics; marks own visits completed or no-show; writes and edits own notes; reads notes of patients they treat.
- **Head doctor (one per clinic):** does everything a doctor does, and reads (never edits) every note of appointments at their clinic.
- **Manager / analyst:** reads reports on no-shows, busy hours, revenue, cancellations, inactive patients and waiting time.

## Data we must store

- **Clinic:** name, district, head doctor.
- **Doctor:** name, specialty, licence number, database login.
- **Patient:** name, phone (international format, e.g. +66812345678), email (optional), date of birth, registration time.
- **Appointment type:** consultation 15 min / 800 THB, check-up 30 min / 1,500 THB, procedure 60 min / 4,500 THB.
- **Shift:** doctor, clinic, start, end.
- **Appointment:** patient, shift and doctor, type, start, end, price at booking, booking time, status, cancel time, reason, replacement.
- **Medical note:** free text for one appointment, and its edit history.
- **Payment:** appointment, method (cash / card / QR / insurance), amount in THB, status (paid / failed / refunded), time.

## The 8 questions (from the brief, in our own words)

1. **Free slots:** at which 15-minute start times can a doctor take an appointment of a given type on a given day (inside a shift, overlapping nothing active)?
2. **Patient visits:** which appointments does a patient have coming up (booked, in the future), and which past visits (any status)?
3. **No-show rate:** per doctor per Bangkok month, no-shows ÷ (completed + no-shows); cancelled appointments don't count.
4. **Busiest hours:** how many active appointments start in each Bangkok hour, per clinic?
5. **Revenue:** per clinic and Bangkok month of payment, paid amounts minus refunds, in THB.
6. **Cancellations:** which doctors have the most real cancellations (count), with reschedules and all cancelled slots shown next to it?
7. **Inactive patients:** who registered over 12 months ago and has no completed visit in the last 12 months (or none ever)?
8. **Waiting time:** the average time between booking and visit for non-cancelled appointments, overall and per type.

## Business rules (things that must ALWAYS be true)

- **A doctor is never double-booked: if two patients book overlapping times at the same moment, exactly one succeeds.**
- A patient is never in two overlapping appointments.
- An appointment lies inside one of its doctor's shifts and starts on a 15-minute mark.
- A doctor never works overlapping shifts; continuous time at one clinic is one shift.
- Status only moves forward: booked → cancelled (before the visit), or completed / no-show (after it starts).
- A reschedule cancels the old appointment with its real cause and links it to the new one.
- Every clinic has exactly one head doctor.
- Only treating doctors, the clinic's head doctor and the patient read a note; only its author edits it.
- Only completed visits are charged, at the price booked; an appointment is paid at most once and refunded at most once.
- Nothing is ever deleted.

How each rule is enforced: [D2, "How the rules are enforced"](../schema/D2_schema.md).

## Numbers

- **Rows per day in the main table:** ~400 appointments (~150,000 a year), ~60 shifts; 6 clinics, ~30 doctors, ~20,000 patients; under 1 GB a year.
- **Peak reads / writes per second:** busiest hour (Monday 08:00–09:00) ≈ 60 bookings (0.02 writes/s, assuming 15% of a day's bookings) and ≈ 600 free-slot lookups (0.2 reads/s, ~10 per booking).
- **How fresh must reports be?** Free slots and bookings: real time. Reports: next day is fine.
- **What must never happen?** Two patients booked into the same doctor's time (the critical write); a note read by anyone other than a treating doctor, the head doctor or the patient; a note edited by anyone but its author; a visit charged twice or charged a different price; any deletion.

**Personal data:** `patients` (read by doctors and reception; the app sees one row; analysts see only id and registration time) and `medical_notes` (most sensitive, see the rule above). **Key assumptions:** pay at the clinic after the visit (no-shows and cancellations pay nothing); payments are a ledger (a refund is a new row); one price per type everywhere; shifts made in advance; patients use an app, doctors have their own database roles. All assumptions: [`assumptions.md`](assumptions.md).
