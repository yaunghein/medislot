-- MediSlot: LIVE DEMO of the twist (who can read the medical notes), ~1 minute
--
-- Run AFTER d2/04_schema.sql and d3/02_seed.sql, as the owner (postgres), in ONE DBeaver editor.
-- Run one statement at a time (Ctrl+Enter). Statements marked "ERROR expected" must fail:
-- in DBeaver, the error shows in the result panel; continue with the next statement.
-- Uses the seed's real roles: reception_role, dr_wichai_t (doctor 7, Dr Wichai Thongdee,
-- not a head doctor) and patient_app_role (patient 4208). It changes no data.
-- The seed made the owner a member of these roles, so SET ROLE works.

SET search_path TO medislot, public;

-- 0. As the owner: how many notes exist in total (the owner ignores RLS)
SELECT count(*) AS all_notes FROM medical_notes;

-- 1. RECEPTION: no access at all (GRANT)
SET ROLE reception_role;
SELECT count(*) FROM medical_notes;          -- ERROR expected: permission denied for table medical_notes
RESET ROLE;

-- 2a. Notes of patients that doctor 7 never treated (no active appointment with him).
--     The owner sees them. Doctor 7 sees NONE of them (RLS).
SELECT count(*) AS owner_sees FROM medical_notes n JOIN appointments a USING (appointment_id)
WHERE a.patient_id NOT IN (SELECT patient_id FROM appointments WHERE doctor_id = 7 AND status <> 'cancelled');
SET ROLE dr_wichai_t;
SELECT count(*) AS doctor_7_sees FROM medical_notes n JOIN appointments a USING (appointment_id)
WHERE a.patient_id NOT IN (SELECT patient_id FROM appointments WHERE doctor_id = 7 AND status <> 'cancelled');
--    -> 0. The same query, a different login, a different answer: the database decides.
RESET ROLE;

-- 2b. DOCTOR 7 (Dr Wichai): sees only the notes of the patients that he treats (RLS)
SET ROLE dr_wichai_t;
SELECT count(*) AS notes_doctor_7_can_read,
       count(*) FILTER (WHERE a.doctor_id <> 7) AS of_them_written_by_other_doctors
FROM medical_notes n JOIN appointments a USING (appointment_id);
--    -> fewer than all_notes. He treated thousands of patients in 18 months, and a treating doctor
--       reads ALL notes of his patients, also the notes of other doctors (D1 rule).

-- 3. DOCTOR 7 tries to EDIT a note that a different doctor wrote: 0 rows changed (RLS: author only)
UPDATE medical_notes SET body = body || ' (edited by Dr Wichai)'
WHERE appointment_id IN (SELECT appointment_id FROM appointments WHERE doctor_id <> 7);
--    -> UPDATE 0: he can READ these notes, but he cannot EDIT them. No error, nothing changes.
RESET ROLE;

-- 4. PATIENT APP for patient 4208: sees only own appointments and own notes (RLS)
SELECT set_config('app.patient_id', '4208', false);   -- the app sets this after the patient logs in
SET ROLE patient_app_role;
SELECT count(*) AS appointments_visible,
       count(DISTINCT patient_id) AS different_patients    -- -> 1: only patient 4208
FROM appointments;
SELECT count(*) AS own_notes FROM medical_notes;
RESET ROLE;
SELECT set_config('app.patient_id', '', false);       -- clean up
