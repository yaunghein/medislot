-- =====================================================================
-- MediSlot live demo (defence / checkpoints)
--
-- Run AFTER schema.sql (and after seed.sql, once we have it).
-- All demo data has its own names (clinic 'DEMO Clinic', doctors with
-- db_user 'demo_dr_a' / 'demo_dr_b', patients with '@demo.test' emails),
-- so it never clashes with the real dataset. Section 0 and section 9 remove
-- it again, so the demo can be run any number of times and never shows up
-- in the results of the 8 questions.
--
-- HOW TO RUN IN DBEAVER: select ONE section and press Alt+X.
-- Some statements are MEANT to fail: when DBeaver asks, choose "Ignore".
-- After every section that switches role, the last line is RESET ROLE.
-- =====================================================================


-- =====================================================================
-- 0. Clean up any earlier demo run (safe to run even if nothing is there)
-- =====================================================================
RESET ROLE;
SET search_path TO medislot, public;

DO $$
DECLARE r RECORD;
BEGIN
  DELETE FROM payments
   WHERE appointment_id IN (SELECT a.appointment_id FROM appointments a
                            JOIN doctors d ON d.doctor_id = a.doctor_id
                            WHERE d.db_user LIKE 'demo\_%');
  DELETE FROM medical_note_versions
   WHERE note_id IN (SELECT n.note_id FROM medical_notes n
                     JOIN appointments a ON a.appointment_id = n.appointment_id
                     JOIN doctors d ON d.doctor_id = a.doctor_id
                     WHERE d.db_user LIKE 'demo\_%');
  DELETE FROM medical_notes
   WHERE appointment_id IN (SELECT a.appointment_id FROM appointments a
                            JOIN doctors d ON d.doctor_id = a.doctor_id
                            WHERE d.db_user LIKE 'demo\_%');
  -- oldest first: a rescheduled appointment always points to a NEWER one
  FOR r IN SELECT a.appointment_id FROM appointments a
           JOIN doctors d ON d.doctor_id = a.doctor_id
           WHERE d.db_user LIKE 'demo\_%' ORDER BY a.appointment_id LOOP
    DELETE FROM appointments WHERE appointment_id = r.appointment_id;
  END LOOP;
  DELETE FROM shifts   WHERE doctor_id IN (SELECT doctor_id FROM doctors WHERE db_user LIKE 'demo\_%');
  DELETE FROM clinics  WHERE name = 'DEMO Clinic';     -- before doctors: the clinic points to its head doctor
  DELETE FROM doctors  WHERE db_user LIKE 'demo\_%';
  DELETE FROM patients WHERE email LIKE '%@demo.test';
END $$;


-- =====================================================================
-- 1. Demo data: 3 doctors (A, B and the clinic's head), 1 clinic, 2 patients,
--    1 shift each for A and B.
--    Date: Fri 15 Jan 2027 (in the future, so the status rules allow bookings)
-- =====================================================================
INSERT INTO doctors (full_name, specialty, license_no, db_user) VALUES
  ('Dr Demo A',    'General practice', 'DEMO-A',    'demo_dr_a'),
  ('Dr Demo B',    'General practice', 'DEMO-B',    'demo_dr_b'),
  ('Dr Demo Head', 'General practice', 'DEMO-HEAD', 'demo_dr_head');

-- the clinic needs its head doctor, so doctors come first
INSERT INTO clinics (name, district, head_doctor_id)
SELECT 'DEMO Clinic', 'Demo', doctor_id FROM doctors WHERE db_user = 'demo_dr_head';

INSERT INTO patients (full_name, phone, email, date_of_birth) VALUES
  ('Demo Patient One', '+66800000001', 'p1@demo.test', '1990-01-01'),
  ('Demo Patient Two', '+66800000002', 'p2@demo.test', '1991-02-02');

INSERT INTO shifts (doctor_id, clinic_id, starts_at, ends_at)
SELECT d.doctor_id, c.clinic_id, '2027-01-15 09:00+07', '2027-01-15 13:00+07'
FROM doctors d, clinics c
WHERE d.db_user IN ('demo_dr_a', 'demo_dr_b') AND c.name = 'DEMO Clinic';


-- =====================================================================
-- 2. CRITICAL WRITE: a doctor is never double-booked
-- =====================================================================
-- 2a. P1 books Dr A for a 60-min procedure at 10:00  -> OK (10:00-11:00)
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT p.patient_id, s.shift_id, s.doctor_id, t.appointment_type_id, '2027-01-15 10:00+07'
FROM patients p, appointment_types t, shifts s JOIN doctors d ON d.doctor_id = s.doctor_id
WHERE p.email = 'p1@demo.test' AND d.db_user = 'demo_dr_a' AND t.type_code = 'procedure';

-- 2b. P2 books Dr A for a 15-min consultation at 10:30 -> FAILS
--     different start time, but it OVERLAPS 10:00-11:00 (why UNIQUE isn't enough)
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT p.patient_id, s.shift_id, s.doctor_id, t.appointment_type_id, '2027-01-15 10:30+07'
FROM patients p, appointment_types t, shifts s JOIN doctors d ON d.doctor_id = s.doctor_id
WHERE p.email = 'p2@demo.test' AND d.db_user = 'demo_dr_a' AND t.type_code = 'consultation';

-- 2c. P2 books Dr A right after, at 11:00 -> OK (ranges are [start, end), back to back is fine)
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT p.patient_id, s.shift_id, s.doctor_id, t.appointment_type_id, '2027-01-15 11:00+07'
FROM patients p, appointment_types t, shifts s JOIN doctors d ON d.doctor_id = s.doctor_id
WHERE p.email = 'p2@demo.test' AND d.db_user = 'demo_dr_a' AND t.type_code = 'consultation';

-- 2d. P1 also books Dr B at 10:30 -> FAILS: P1 is already with Dr A 10:00-11:00
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT p.patient_id, s.shift_id, s.doctor_id, t.appointment_type_id, '2027-01-15 10:30+07'
FROM patients p, appointment_types t, shifts s JOIN doctors d ON d.doctor_id = s.doctor_id
WHERE p.email = 'p1@demo.test' AND d.db_user = 'demo_dr_b' AND t.type_code = 'consultation';

-- 2e. P2 books Dr B at 09:00 -> OK (used below: Dr B treats P2, not P1)
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT p.patient_id, s.shift_id, s.doctor_id, t.appointment_type_id, '2027-01-15 09:00+07'
FROM patients p, appointment_types t, shifts s JOIN doctors d ON d.doctor_id = s.doctor_id
WHERE p.email = 'p2@demo.test' AND d.db_user = 'demo_dr_b' AND t.type_code = 'checkup';

-- 2f. A booking at 12:07 (off the 15-minute grid) -> FAILS
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT p.patient_id, s.shift_id, s.doctor_id, t.appointment_type_id, '2027-01-15 12:07+07'
FROM patients p, appointment_types t, shifts s JOIN doctors d ON d.doctor_id = s.doctor_id
WHERE p.email = 'p1@demo.test' AND d.db_user = 'demo_dr_a' AND t.type_code = 'consultation';

-- 2g. A 60-min procedure at 12:30 would end 13:30, after the shift ends at 13:00 -> FAILS
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT p.patient_id, s.shift_id, s.doctor_id, t.appointment_type_id, '2027-01-15 12:30+07'
FROM patients p, appointment_types t, shifts s JOIN doctors d ON d.doctor_id = s.doctor_id
WHERE p.email = 'p1@demo.test' AND d.db_user = 'demo_dr_a' AND t.type_code = 'procedure';

-- what is booked now (times in Bangkok)
SELECT d.full_name AS doctor, p.full_name AS patient, t.type_code,
       to_char(a.starts_at AT TIME ZONE 'Asia/Bangkok', 'HH24:MI') AS starts,
       to_char(a.ends_at   AT TIME ZONE 'Asia/Bangkok', 'HH24:MI') AS ends,
       a.price_thb, a.status
FROM appointments a
JOIN doctors d  ON d.doctor_id  = a.doctor_id
JOIN patients p ON p.patient_id = a.patient_id
JOIN appointment_types t ON t.appointment_type_id = a.appointment_type_id
WHERE d.db_user LIKE 'demo\_%'
ORDER BY d.full_name, a.starts_at;


-- =====================================================================
-- 3. Roles for the demo doctors (in seed.sql this is a loop over all doctors)
--    NOLOGIN: no passwords in our files. postgres needs membership to SET ROLE.
-- =====================================================================
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'demo_dr_a') THEN CREATE ROLE demo_dr_a NOLOGIN IN ROLE doctor_role; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'demo_dr_b') THEN CREATE ROLE demo_dr_b NOLOGIN IN ROLE doctor_role; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'demo_dr_head') THEN CREATE ROLE demo_dr_head NOLOGIN IN ROLE doctor_role; END IF;
END $$;
GRANT demo_dr_a, demo_dr_b, demo_dr_head, reception_role, analyst_role, patient_app_role TO postgres;


-- =====================================================================
-- 4. Dr A (treats P1) writes and edits a note
-- =====================================================================
SET ROLE demo_dr_a;

INSERT INTO medical_notes (appointment_id, body)
SELECT a.appointment_id, 'P1: blood pressure high, recheck in 2 weeks'
FROM appointments a JOIN patients p ON p.patient_id = a.patient_id
WHERE p.email = 'p1@demo.test' AND a.status = 'booked';

SELECT note_id, body FROM medical_notes;                 -- Dr A sees the note

UPDATE medical_notes SET body = 'P1: blood pressure high, recheck in 1 week'
WHERE body LIKE 'P1:%';                                  -- the author can edit: UPDATE 1

DELETE FROM medical_notes;                               -- FAILS: nobody can delete

RESET ROLE;


-- =====================================================================
-- 5. Dr B does NOT treat P1
-- =====================================================================
SET ROLE demo_dr_b;

SELECT note_id, body FROM medical_notes;                 -- 0 rows (row-level security)

UPDATE medical_notes SET body = 'changed by B';          -- UPDATE 0: not visible, not the author

INSERT INTO medical_notes (appointment_id, body)         -- FAILS: not Dr B's appointment
SELECT a.appointment_id, 'fake note'
FROM appointments a JOIN patients p ON p.patient_id = a.patient_id
WHERE p.email = 'p1@demo.test' AND a.status = 'booked';

RESET ROLE;


-- =====================================================================
-- 5b. The clinic's head doctor: reads every note at the clinic, edits none
-- =====================================================================
SET ROLE demo_dr_head;

SELECT note_id, body FROM medical_notes;                 -- sees Dr A's note about P1 (head of DEMO Clinic)

UPDATE medical_notes SET body = 'changed by the head';   -- UPDATE 0: only the author can edit

INSERT INTO medical_notes (appointment_id, body)         -- FAILS: not the head's own appointment
SELECT a.appointment_id, 'note by the head'
FROM appointments a JOIN patients p ON p.patient_id = a.patient_id
WHERE p.email = 'p1@demo.test' AND a.status = 'booked';

RESET ROLE;


-- =====================================================================
-- 6. Reception: all appointments, but no notes
-- =====================================================================
SET ROLE reception_role;

SELECT count(*) AS appointments_reception_sees FROM appointments;   -- works

SELECT * FROM medical_notes;                             -- FAILS: permission denied (GRANT)

UPDATE appointments SET starts_at = starts_at + interval '15 minutes';  -- FAILS: can't move appointments

RESET ROLE;


-- =====================================================================
-- 7. Patient app: only its own patient's data
-- =====================================================================
-- the app says "this is patient P1" after the patient logs in.
-- (we look the id up first, as ourselves; the real app knows it from its own login)
SELECT set_config('app.patient_id',
       (SELECT patient_id::text FROM patients WHERE email = 'p1@demo.test'), false);

SET ROLE patient_app_role;

SELECT note_id, body FROM medical_notes;                 -- P1's own note (read only)
SELECT appointment_id, starts_at, status FROM appointments;  -- only P1's appointment
SELECT full_name FROM patients;                          -- only P1

UPDATE medical_notes SET body = 'x';                     -- FAILS: patients can't edit notes

SELECT to_char(slot_start AT TIME ZONE 'Asia/Bangkok', 'HH24:MI') AS free_consultation_starts
FROM free_slots((SELECT doctor_id FROM doctors WHERE full_name = 'Dr Demo A'),
                '2027-01-15', 'consultation');           -- free times only, never who booked

RESET ROLE;
RESET app.patient_id;


-- =====================================================================
-- 8. Reschedule in one call, then Q6-style counting
-- =====================================================================
-- P2 moves the 11:00 consultation with Dr A to 12:00 (patient's request)
SELECT reschedule_appointment(
         (SELECT a.appointment_id FROM appointments a
          JOIN patients p ON p.patient_id = a.patient_id
          JOIN doctors d  ON d.doctor_id  = a.doctor_id
          WHERE p.email = 'p2@demo.test' AND d.db_user = 'demo_dr_a' AND a.status = 'booked'),
         '2027-01-15 12:00+07', 'patient_request') AS new_appointment_id;

-- old one: cancelled, real cause kept, linked to the new one
SELECT a.appointment_id,
       to_char(a.starts_at AT TIME ZONE 'Asia/Bangkok', 'HH24:MI') AS starts,
       a.status, a.cancel_reason, a.rescheduled_to_id
FROM appointments a JOIN doctors d ON d.doctor_id = a.doctor_id
WHERE d.db_user = 'demo_dr_a' ORDER BY a.appointment_id;

-- Q6 style: all cancelled slots vs really cancelled vs rescheduled
SELECT d.full_name,
       count(*) FILTER (WHERE a.status = 'cancelled')                             AS all_cancelled_slots,
       count(*) FILTER (WHERE a.status = 'cancelled' AND a.rescheduled_to_id IS NULL) AS really_cancelled,
       count(*) FILTER (WHERE a.rescheduled_to_id IS NOT NULL)                       AS rescheduled
FROM appointments a JOIN doctors d ON d.doctor_id = a.doctor_id
WHERE d.db_user LIKE 'demo\_%'
GROUP BY d.full_name;

-- the note history kept by the edit in section 4 (owner / auditor view)
SELECT v.note_id, v.old_body, v.changed_by FROM medical_note_versions v
JOIN medical_notes n ON n.note_id = v.note_id
WHERE n.body LIKE 'P1:%';


-- =====================================================================
-- 8b. Payments: only a completed visit is charged
-- =====================================================================
-- P1's procedure is still 'booked' (it's in the future) -> FAILS: only completed visits are paid
SET ROLE reception_role;
INSERT INTO payments (appointment_id, method, status)
SELECT a.appointment_id, 'card', 'paid'
FROM appointments a JOIN patients p ON p.patient_id = a.patient_id
WHERE p.email = 'p1@demo.test' AND a.status = 'booked';
RESET ROLE;


-- =====================================================================
-- 9. Clean up: remove all demo data (same as section 0)
--    The roles demo_dr_a / demo_dr_b stay; they are harmless and reused next time.
-- =====================================================================
RESET ROLE;

DO $$
DECLARE r RECORD;
BEGIN
  DELETE FROM payments
   WHERE appointment_id IN (SELECT a.appointment_id FROM appointments a
                            JOIN doctors d ON d.doctor_id = a.doctor_id
                            WHERE d.db_user LIKE 'demo\_%');
  DELETE FROM medical_note_versions
   WHERE note_id IN (SELECT n.note_id FROM medical_notes n
                     JOIN appointments a ON a.appointment_id = n.appointment_id
                     JOIN doctors d ON d.doctor_id = a.doctor_id
                     WHERE d.db_user LIKE 'demo\_%');
  DELETE FROM medical_notes
   WHERE appointment_id IN (SELECT a.appointment_id FROM appointments a
                            JOIN doctors d ON d.doctor_id = a.doctor_id
                            WHERE d.db_user LIKE 'demo\_%');
  FOR r IN SELECT a.appointment_id FROM appointments a
           JOIN doctors d ON d.doctor_id = a.doctor_id
           WHERE d.db_user LIKE 'demo\_%' ORDER BY a.appointment_id LOOP
    DELETE FROM appointments WHERE appointment_id = r.appointment_id;
  END LOOP;
  DELETE FROM shifts   WHERE doctor_id IN (SELECT doctor_id FROM doctors WHERE db_user LIKE 'demo\_%');
  DELETE FROM clinics  WHERE name = 'DEMO Clinic';     -- before doctors: the clinic points to its head doctor
  DELETE FROM doctors  WHERE db_user LIKE 'demo\_%';
  DELETE FROM patients WHERE email LIKE '%@demo.test';
END $$;
