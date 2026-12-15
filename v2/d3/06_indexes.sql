-- MediSlot D3: performance indexes
-- Run this file after ../d2/04_schema.sql (and after 02_seed.sql if you want to compare plans).
-- 07_explain_before_after.md shows the plans before and after these indexes.
--
-- The schema already has these indexes (from constraints):
--   - a B-tree index for each PRIMARY KEY and UNIQUE constraint
--   - GiST indexes from the 4 EXCLUDE constraints, for example (doctor_id, time range) on appointments.
--     Q1 already uses this index to find the appointments that overlap a slot.
--   - partial unique indexes on payments (appointment_id) for 'paid' and 'refunded'
-- PostgreSQL does NOT make an index for a foreign key. We add only the indexes that a real query needs.

SET search_path TO medislot, public;

-- 1. Q1 (free slots): find the shifts of one doctor on one Bangkok day.
--    The function free_slots() uses the expression (starts_at AT TIME ZONE 'Asia/Bangkok')::date.
--    An index on the SAME expression lets PostgreSQL use it. Without this index, PostgreSQL reads all
--    shifts of the doctor (~540 rows in 18 months) and removes all except 1 or 2.
--    This expression is permitted in an index because timezone(text, timestamptz) is IMMUTABLE.
CREATE INDEX IF NOT EXISTS shifts_doctor_bangkok_day_idx
  ON shifts (doctor_id, ((starts_at AT TIME ZONE 'Asia/Bangkok')::date));

-- 2. Q2 (patient visits): all appointments of one patient, sorted by time.
--    Without this index, PostgreSQL reads all appointments (sequential scan).
--    The same index also helps:
--      - Q7 (the last visit of each patient),
--      - the RLS policy of the patient app (patient_id = current_patient_id()),
--      - the RLS policy of doctors on notes (the join on patient_id).
CREATE INDEX IF NOT EXISTS appointments_patient_starts_idx
  ON appointments (patient_id, starts_at);

-- 3. The RLS policies on medical_notes and the joins from notes to appointments use appointment_id.
--    It is a foreign key, so PostgreSQL has no index for it.
CREATE INDEX IF NOT EXISTS medical_notes_appointment_idx
  ON medical_notes (appointment_id);

ANALYZE shifts;
ANALYZE appointments;
ANALYZE medical_notes;

-- Indexes that we did NOT add (and the reason):
--   - appointments (starts_at) for the reports Q3-Q6: the reports read most rows of a period, and they run
--     a few times each day (D1: < 5 s, next-day freshness). A sequential scan is fast at our size.
--   - payments (paid_at) for Q5: same reason. Q5 reads all payments.
--   - appointments (status): only 4 values. An index on it does not help.
