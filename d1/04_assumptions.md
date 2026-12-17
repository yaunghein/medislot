# D1. Assumptions

The brief does not give all the facts. This file lists the facts that we decided ourselves.

- **(DB)** = the database enforces this assumption (constraint, trigger, `GRANT` or RLS). D2 shows how.
- No mark = we state the assumption, but the database does not check it.

## 1. Clinics and doctors

1. All 6 clinics are general practice clinics. All ~30 doctors are general practitioners. We keep `doctors.specialty` for future specialist clinics.
2. Each doctor can do each appointment type. Each clinic can do procedures. We do not keep data about rooms.
3. Each clinic has exactly one head doctor. A doctor is the head of one clinic at most. (DB)
4. The head doctor reads all the notes of appointments at the clinic. The head doctor edits only own notes. (DB)
5. There are only 2 kinds of doctor: regular doctor and head doctor. `clinics.head_doctor_id` records the head doctor. There is no separate role for head doctors.
6. Only the administrator changes the head doctor of a clinic. Reason: the head doctor can read all the notes of the clinic.
7. Each doctor has a database login (`db_user`). (DB) All receptionists share one role. All analysts share one role.

## 2. Shifts and time

1. The administrator makes the shifts before the day of work.
2. Shifts start and end on a 15-minute mark. (DB)
3. A doctor works one continuous shift at one clinic. Example: enter 08:00–16:00, not 08:00–12:00 + 12:00–16:00. Shifts that touch at the same clinic are not permitted. (DB)
4. A doctor can have a lunch break. The break is the gap between 2 shifts.
5. The clinic gives the doctor time to travel between shifts at 2 different clinics. The database does not keep distances, so it does not check the travel time.
6. Clinics open from 08:00 to 20:00. Shifts are only in this time. The database does not keep opening hours.
7. There are no breaks inside a shift. Patients can book all of the shift.
8. Thailand has no daylight saving time. Bangkok is always UTC+7. So the 15-minute grid in UTC is also the 15-minute grid in Bangkok time.

## 3. Appointments

1. An appointment has one doctor and one patient. A shift has one clinic.
2. A visit is a completed appointment.
3. An appointment starts on a 15-minute mark (10:00, 10:15, ...). It is fully inside one shift of its doctor. (DB)
4. The status moves only forward. (DB)
   - `booked` → `cancelled`, before the start.
   - `booked` → `completed` or `no_show`, after the start.
   - `cancelled`, `completed` and `no_show` are final.
5. A reschedule is one call to `reschedule_appointment()`. (DB) The function does 3 steps:
   - It cancels the old appointment with its real cause (`patient_request`, `doctor_unavailable` or `other`).
   - It books the new appointment (new ID, new booking time).
   - It sets `rescheduled_to_id` on the old appointment.
   If one step fails, no step has an effect. Nobody moves an appointment to a new time.
6. Each appointment is rescheduled one time at most. The new appointment can be rescheduled again, so a chain A → B → C is possible. (DB)
7. The new appointment is for the same patient. It is booked at or after the time of the cancellation. (DB)
8. If staff cancel and book again by hand, the database does not know that it is a reschedule. It counts as a real cancellation.
9. Reception books walk-in patients when they arrive. Their waiting time (Q8) is about 0.
10. Q4 counts an appointment in the hour when it starts.

## 4. Money

1. Each type has one price for all clinics and all doctors. The brief gives no price differences.
2. Prices can change. Old appointments keep the price from the time of the booking. (DB)
3. The patient pays at the clinic after the visit. Only a completed appointment is charged, in full, at its booked price. (DB) No-shows and cancellations pay nothing.
4. Payments are a ledger. Each money event is a new row: a failed card attempt, a payment, a refund. Nobody changes or deletes a row. (DB)
5. An appointment is paid one time at most and refunded one time at most. (DB) A refund is the full paid amount.
6. The database sets the amount (the booked price, or the paid amount for a refund). Staff do not type it. (DB)
7. Insurance companies pay at night (01:00–03:00 Bangkok time). So a payment on the 1st day of a month is in the previous month in UTC. Q5 uses the Bangkok month.
8. A completed visit without a paid row is unpaid. Q5 does not count it as revenue.
9. Insurance is a payment method (`method = 'insurance'`), with status `paid` as the other methods. We do not keep insurance companies or claims (no table for them).
10. A refund returns money that the patient paid after the visit (for example a wrong charge or a complaint). The paid row stays, and the refund is a new row. We do not keep the reason for a refund (no `refund_reason` column). This is a limit.

## 5. Patients, notes and access

1. Patients do not connect to the database. They use an app. The app connects as `patient_app_role` and tells the database which patient it is (`app.patient_id`). (DB)
2. Each patient is a separate record. The database has no family links. Reception helps parents who act for their children.
3. Phone numbers use the international E.164 format (`+66812345678`). They are not unique, because family members can share one phone. (DB)
4. Email is optional, but unique when it is given. Upper case and lower case are the same (`Ana@x.com` = `ana@x.com`). (DB)
5. Text columns have no length limit (`TEXT`). The real rules are `CHECK` constraints: names 1–200 characters, phone in E.164, email in a basic format. (DB)
6. A doctor who treats a patient can read all the notes of that patient (continuity of care), not only own notes. (DB)
7. This access starts when the patient has an active appointment with the doctor, also a future appointment. (DB)
8. Only the author of a note (the doctor of its appointment) can edit it. The database keeps each old version in `medical_note_versions`. (DB)
9. Nobody deletes data. Staff cancel appointments by status and correct notes by an edit. Patients stay in the database for their medical history. (DB)
10. We keep all data for 5 years at minimum.
11. Analysts see only `patient_id` and `registered_at` of patients. They do not see names, phones, emails or dates of birth. (DB)
12. The app sends user input as query parameters. It does not put user input into the SQL text. This prevents SQL injection.

## 6. Numbers

1. ~400 appointments each weekday. ~25 doctors work each weekday. At weekends there are ~80 appointments each day: each doctor works on Saturday every 2 weeks, 2 clinics open on Sundays, and weekend shifts are 4 hours (09:00–13:00).
2. The busiest hour (Monday 08:00–09:00) has 15% of the activity of the day.
3. A patient does ~10 free-slot lookups for each booking.
4. Type mix: 60% consultation, 30% check-up, 10% procedure.
5. Outcomes: ~82% completed, ~8% no-show, ~9% cancelled.

`03_numbers_and_calculations.md` gives the calculations from these numbers.
