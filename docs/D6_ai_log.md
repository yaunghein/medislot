# D6. AI log: MediSlot

Every entry: the prompt (what we asked), what the AI answered, what was wrong, how we checked it, and what we changed.
Started 13 Dec 2026. Add new entries at the bottom.

---

## 1. First schema design (base version)

- **Prompt:** the "Senior Data Architect" prompt in [`original_design_prompt.md`](original_design_prompt.md), with the business rules, the 8 questions, the critical write and the twist.
- **AI answer:** the base D1, D2 and `schema.sql`.
- **What was wrong:** D1 said "~400 appointments per day" and also "~2 bookings per second at peak" and "~50 free-slot lookups per second". 2 per second is 7,200 bookings in one hour, which is 18 days of bookings.
- **How we checked:** multiplied the peak rate by 3,600 seconds and compared it with the daily total.
- **Change:** recalculated from the daily number (15% of 400 in the busiest hour = ~60 per hour, ~0.02 per second; ~10 lookups per booking = ~0.2 per second) and added a storage estimate.

## 2. Missing rule: a patient could be double-booked

- **Prompt:** "compare my version and my teammate's version, what is the difference?"
- **AI answer (base schema):** one `EXCLUDE` that stops a doctor being double-booked.
- **What was wrong:** nothing stopped one patient being booked with two doctors at the same time (Dr A at Sukhumvit 10:00 and Dr B at Silom 10:05).
- **How we checked:** inserted those two bookings; both were accepted.
- **Change:** a second `EXCLUDE` on `patient_id` + time range; the same test now rejects the second booking.

## 3. Too much privilege: any doctor could change any appointment

- **Prompt:** same comparison as entry 2.
- **AI answer (base schema):** `GRANT UPDATE (status) ON appointments TO doctor_role`.
- **What was wrong:** with no row rule, Dr A could mark Dr B's patient as a no-show, which would also make Q3 (no-show rate) wrong.
- **How we checked:** as `dr_a`, ran an UPDATE on Dr B's appointment; it changed 1 row before the fix.
- **Change:** row-level security on `appointments`: a doctor updates only rows where `doctor_id = current_doctor_id()`. The same UPDATE now changes 0 rows.

## 4. Note history recorded the wrong person

- **Prompt:** "both doctors should be able to see the notes, but only the doctor who wrote it can rewrite it; should there be a no-delete policy?"
- **AI answer:** a trigger that copies the old note text into `medical_note_versions`, written as `SECURITY DEFINER` so doctors needed no rights on the history table.
- **What was wrong:** `SECURITY DEFINER` runs as the table owner, so `changed_by` recorded the owner instead of the doctor who edited the note. An audit trail that hides the editor is useless.
- **How we checked:** edited a note as `dr_a` and read the history as the owner: `changed_by` was the owner's name.
- **Change:** the trigger now runs as the caller; doctors get INSERT (but no SELECT) on the history table. Retested: `changed_by = dr_a`.

## 5. "rescheduled" as a cancel reason hid who caused the change

- **Prompt:** "so if the cancelled is marked as rescheduled for the reason, then do we still count that as cancelled?" (our own question)
- **AI answer (earlier):** `cancel_reason` values including `rescheduled`.
- **What was wrong:** a patient moving the appointment and a doctor being unavailable both became `rescheduled`, so Q6 couldn't tell who caused it, and rescheduled appointments were mixed into the cancellation count.
- **How we checked:** reasoning through Q6's definition with an example (10 cancelled of which 8 rescheduled vs 6 really cancelled).
- **Change:** removed `rescheduled` from the reasons; added `rescheduled_to_id` (link to the replacement) so a reschedule keeps its real cause and Q6 can count real cancellations and reschedules separately.

## 6. Patient app reschedule lost its link

- **Prompt:** "we should add both right? and also add in assumptions that we can only reschedule once" (the reschedule function and the link rules)
- **AI answer:** `reschedule_appointment()`: cancel the old appointment, book the new one, then set `old.rescheduled_to_id = new id`.
- **What was wrong:** when the patient app called it, the new appointment was booked but the link was silently not saved. The patient app's update policy only allowed updating `booked` rows, so after the cancel step the old row was invisible and the link UPDATE changed 0 rows. The reschedule would have been counted as a real cancellation.
- **How we checked:** ran the function as the patient app role and looked at the result: old appointment cancelled, `rescheduled_to_id` empty.
- **Change:** the policy now also allows linking an own cancelled appointment that has no link yet, and the function raises an error (undoing everything) if the link UPDATE doesn't change exactly 1 row. Retested: link saved.

## 7. Hidden assumptions we found by questioning the design

- **Prompts:** "base version doesn't have clinic open and close time, should it be added?", "why is there a price in appointment types and in appointments?", "any more hidden assumptions?"
- **AI answer (base):** a schema that was correct for its rules, but several rules were never written down.
- **What was wrong:** unstated assumptions: one price for every clinic and doctor; payment model (no payments table); opening hours not stored; shifts touching at the same clinic blocked a 12:30 procedure; rescheduling could happen two ways; status could move backwards; the app would have run with reception's privileges.
- **How we checked:** went through the schema rule by rule and tested each case with real inserts as each role.
- **Change:** 20 assumptions written into `D1_requirements.md`; four of them fixed in the schema (shift merge `EXCLUDE`, reschedule = cancel + rebook + link, status trigger, `patient_app_role` with RLS and `free_slots()`).

## 8. Loophole review: roles could type values the database should set

- **Prompt:** "are there any loopholes in our schema, or is this enough to get full marks for requirements and D2?"
- **AI answer (earlier):** table-level `GRANT INSERT` on `appointments` (reception, patient app), `medical_notes` and `medical_note_versions` (doctors); the trigger only filled `price_thb` when it was NULL.
- **What was wrong:** a role could send any column. Reception booked a 4,500 THB procedure for 0 THB with a booking time six months in the past (breaks Q5 revenue and Q8 waiting time); a doctor wrote a note with a fake date; a doctor inserted a fake history entry "changed by" another doctor.
- **How we checked:** ran each attack as the real role on the old schema: all three succeeded.
- **Change:** column-level `GRANT INSERT` so roles send only the booking (patient, shift, doctor, type, start) or the note (appointment, text); prices, times, status and `changed_by` always come from defaults and triggers; an RLS policy accepts a history row only if it is the note's real current text. Retested: all three attacks rejected, normal booking, notes, edits and rescheduling still work, live demo unchanged.
