# MediSlot: full list of assumptions

Companion to `D1_requirements.md` (which lists only the key ones). (DB) = enforced by the database; the rest are stated assumptions.

## Clinics and doctors

- All 6 clinics are general practice clinics and all ~30 doctors are general practitioners. `doctors.specialty` is kept for future specialist clinics.
- Any doctor can do any appointment type, and every clinic can do procedures. Rooms are not modelled.
- Each clinic has exactly one head doctor, and a doctor heads at most one clinic (DB). The head reads every note of appointments at their clinic (any doctor's) but edits only their own. There are only two kinds of doctor (regular and head); headship is stored in `clinics.head_doctor_id`, not as a separate role.
- Only the database administrator changes a clinic's head doctor (separation of duties: being head gives access to all notes of the clinic).
- Every doctor has a database role (`db_user`, NOT NULL) (DB); reception and analysts share one role each.

## Shifts and time

- Shifts are created in advance by the clinic and start and end on 15-minute marks (DB).
- A booking starts on a 15-minute mark (10:00, 10:15, ...) and lies completely inside one of the doctor's shifts, at that shift's clinic (DB).
- A doctor's continuous working time at one clinic is one shift (09:00-17:00, not 09:00-13:00 + 13:00-17:00); touching shifts at the same clinic are rejected (DB).
- The clinic leaves travel time between shifts at different clinics; distances are not stored, so the database doesn't check it.
- Clinics only schedule shifts within their opening hours; opening hours are not stored.
- Doctors have no breaks inside a shift; the whole shift is bookable.
- Thailand has no daylight saving time; the 15-minute grid check relies on Bangkok being a whole number of hours from UTC.

## Appointments

- One doctor and one patient per appointment; one clinic per shift.
- A visit = a completed appointment.
- Status only moves forward: `booked` -> `cancelled` (before the visit) or `booked` -> `completed` / `no_show` (once the visit has started). These three are final (DB).
- Rescheduling is one call to `reschedule_appointment()`: it cancels the old appointment with its real cause (`patient_request` / `doctor_unavailable` / `other`), books the new one (new id, new booking time) and sets the old one's `rescheduled_to_id`. If any step fails, nothing changes (DB). Appointments are never moved in place.
- Each appointment can be rescheduled only once (its link can't change); the new appointment can be rescheduled again, so reschedules form a chain A -> B -> C (DB).
- The replacement belongs to the same patient and is booked at or after the cancellation (DB).
- If staff cancel and rebook by hand instead of using the function, the database can't know it was a reschedule; it counts as a real cancellation.
- Walk-ins are booked when they arrive, so their waiting time (Q8) is about 0.
- Q4 counts an appointment in the hour it starts.

## Money

- A type has one price for every clinic and every doctor (the brief gives no price differences).
- Prices can change; past appointments keep the price they were booked at (DB).
- Pay at the clinic after the visit: only a completed appointment is charged, in full, at its booked price (DB); no-shows and cancellations pay nothing.
- Payments are a ledger, like OrbitEats' `payments`: every event is a row (a failed card attempt, the payment, a refund), and rows are never changed or deleted (DB). An appointment is paid at most once and refunded at most once (DB).
- The amount is always set by the database (the booked price, or the paid amount for a refund), never typed by staff (DB).
- Revenue (Q5) = paid amounts minus refunds, by the Bangkok month of the payment.
- A completed visit is assumed to be paid before the patient leaves; a visit with no `paid` row is unpaid and shows up in reports as such.

## Patients, notes and access

- Patients never connect to the database; they use an app that connects as `patient_app_role` and says which patient it is (`app.patient_id`) (DB).
- Patients are independent records: there are no family links, and a doctor's access comes only from treating that patient. Parents or guardians acting for children are handled at reception, outside the database.
- Phone numbers are stored in international E.164 format (`+66812345678`) and are not unique (family members may share one); email is optional but unique when given (DB).
- Text has no arbitrary length limit (`TEXT`); real limits and formats are `CHECK`s: names 1–200 characters, phone E.164, email basic format (DB).
- A doctor treating a patient may read all that patient's notes (continuity of care), not only their own (DB). Access starts as soon as any non-cancelled appointment exists, even a future one.
- Only the author of a note (the doctor of its appointment) can edit it; every earlier version is kept in `medical_note_versions` (DB).
- Nothing is ever deleted: appointments are cancelled by status, notes are corrected, patients stay for the medical history (DB). Data is kept at least 5 years.
- The app sends user input as query parameters, never glued into SQL text (prevents SQL injection). Our own functions take typed parameters.
