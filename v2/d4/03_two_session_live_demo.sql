-- MediSlot D4: two-session test for the LIVE DEMO: two PATIENTS book the same slot in the patient app
-- (the brief: "two patients book the same slot at once: exactly one succeeds").
--
-- Each DBeaver editor plays one patient logged in to the app. The app connects as
-- patient_app_role and sets app.patient_id after the patient logs in (we simulate this).
-- The automatic version of this test (as reception_role) is 04_two_session_test.sh (output: 05_test_output.txt).
-- The same EXCLUDE constraint stops both: it does not matter who books.
-- Preparation:
--   1. DBeaver: "Open separate connection for each editor" must be ON.
--   2. Both editors: "Manual commit" (the transaction mode button in the toolbar).
--   3. Run block 0 one time, in editor A, as the owner (postgres).
-- Then run one statement at a time (Ctrl+Enter), in the order of the blocks.
-- DBeaver asks for :slot. Type the value with quotes, for example '2026-12-19 09:00:00+07'.
-- Patients 4208 and 204 have no other future booking, so only the DOCTOR rule can stop them.

-- =====================================================================
-- 0. (editor A, owner, one time) find the next free 15-minute slots of doctor 7
--    (Q1 function, called for each of the next 7 days; at least 1 hour from now, so the
--    slot does not start during the demo). Copy the first slot_start: that is :slot.
-- =====================================================================
SET search_path TO medislot, public;
SELECT f.slot_start, f.clinic
FROM generate_series((now() AT TIME ZONE 'Asia/Bangkok')::date,
                     (now() AT TIME ZONE 'Asia/Bangkok')::date + 6, interval '1 day') AS d
CROSS JOIN LATERAL free_slots(7, d::date, 'consultation') AS f
WHERE f.slot_start > now() + interval '1 hour'
ORDER BY f.slot_start
LIMIT 3;

-- =====================================================================
-- 1. EDITOR A = patient 4208 logs in to the app and books. Do NOT commit yet.
-- =====================================================================
SET search_path TO medislot, public;
SELECT set_config('app.patient_id', '4208', false);   -- the app does this after the login
SET ROLE patient_app_role;
BEGIN;
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT current_patient_id(), s.shift_id, 7,
       (SELECT appointment_type_id FROM appointment_types WHERE type_code = 'consultation'), :slot
FROM shifts s WHERE s.doctor_id = 7 AND s.starts_at <= :slot AND s.ends_at > :slot
RETURNING appointment_id, patient_id, status;
-- Result: 1 row, patient 4208, booked. Not committed: other sessions cannot see it yet.

-- =====================================================================
-- 2. EDITOR B = patient 204 logs in to the app and books THE SAME slot.
-- =====================================================================
SET search_path TO medislot, public;
SELECT set_config('app.patient_id', '204', false);
SET ROLE patient_app_role;
BEGIN;
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT current_patient_id(), s.shift_id, 7,
       (SELECT appointment_type_id FROM appointment_types WHERE type_code = 'consultation'), :slot
FROM shifts s WHERE s.doctor_id = 7 AND s.starts_at <= :slot AND s.ends_at > :slot
RETURNING appointment_id, patient_id, status;
-- Result: editor B WAITS. Show this to the audience.
-- Note: patient 204 can NOT see patient 4208's booking (RLS: own rows only),
-- but the EXCLUDE constraint checks ALL rows. The rule does not depend on what a user can see.

-- =====================================================================
-- 3. EDITOR A: commit.
-- =====================================================================
COMMIT;
-- Result in editor B (immediately):
--   ERROR: conflicting key value violates exclusion constraint "appointments_no_double_booking"

-- =====================================================================
-- 4. EDITOR B: end the failed transaction, and log out.
-- =====================================================================
ROLLBACK;
RESET ROLE;

-- =====================================================================
-- 5. EDITOR A = patient 4208 sees the booking in the app, then cancels it (cleans up the demo).
-- =====================================================================
SELECT appointment_id, status FROM appointments WHERE starts_at = :slot;   -- 1 row (own booking only)
BEGIN;
UPDATE appointments SET status = 'cancelled', cancelled_at = now(), cancel_reason = 'patient_request'
WHERE starts_at = :slot AND status = 'booked';
COMMIT;
RESET ROLE;
SELECT set_config('app.patient_id', '', false);
-- Option for questions: repeat steps 1-2, then in step 3 use ROLLBACK instead of COMMIT.
-- Then patient 204's booking SUCCEEDS (the slot became free).
