-- MediSlot D4: two-session test for the LIVE DEMO (DBeaver or two psql windows)
--
-- Preparation:
--   1. Open TWO SQL editors in DBeaver on the same database. Each editor must have its OWN connection:
--      DBeaver: right-click the connection > "Open separate connection for each editor" must be ON
--      (Preferences > Editors > SQL Editor > "Open separate connection for each editor").
--   2. In BOTH editors, set "Manual commit" (the transaction mode button in the toolbar).
--   3. Run block 0 one time, in editor A.
-- Then run the blocks in the given order. Run one statement at a time (Ctrl+Enter).
-- The automatic version of this test is 04_two_session_test.sh (output: 05_test_output.txt).

-- =====================================================================
-- 0. (editor A, one time) find a free 15-minute slot of doctor 7 on the day after tomorrow
-- =====================================================================
SET search_path TO medislot, public;
SELECT slot_start, clinic
FROM free_slots(7, (now() AT TIME ZONE 'Asia/Bangkok')::date + 2, 'consultation')
LIMIT 3;
-- Write down the first slot_start. The blocks below use the parameter :slot.
--   DBeaver: it asks for the value of :slot when you run the statement. Type the value with quotes,
--            for example '2026-12-17 08:00:00+07'.
--   psql:    \set slot '''2026-12-17 08:00:00+07'''

-- =====================================================================
-- 1. EDITOR A: book the slot for patient 4208. Do NOT commit yet.
-- =====================================================================
SET search_path TO medislot, public;
SET ROLE reception_role;
BEGIN;
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT 4208, s.shift_id, 7, (SELECT appointment_type_id FROM appointment_types WHERE type_code = 'consultation'), :slot
FROM shifts s WHERE s.doctor_id = 7 AND s.starts_at <= :slot AND s.ends_at > :slot
RETURNING appointment_id, starts_at AT TIME ZONE 'Asia/Bangkok' AS starts_bangkok, status;
-- Result: 1 row, status booked. The row is not visible to other sessions yet.

-- =====================================================================
-- 2. EDITOR B: book THE SAME slot for patient 204.
-- =====================================================================
SET search_path TO medislot, public;
SET ROLE reception_role;
BEGIN;
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT 204, s.shift_id, 7, (SELECT appointment_type_id FROM appointment_types WHERE type_code = 'consultation'), :slot
FROM shifts s WHERE s.doctor_id = 7 AND s.starts_at <= :slot AND s.ends_at > :slot
RETURNING appointment_id;
-- Result: editor B WAITS (the statement does not finish). Show this to the audience.

-- =====================================================================
-- 3. EDITOR A: commit.
-- =====================================================================
COMMIT;
-- Result in editor B (immediately):
--   ERROR: conflicting key value violates exclusion constraint "appointments_no_double_booking"
-- Exactly one booking succeeded.

-- =====================================================================
-- 4. EDITOR B: end the failed transaction.
-- =====================================================================
ROLLBACK;

-- =====================================================================
-- 5. EDITOR A: show the result, then remove the demo booking (cancel = the normal way).
-- =====================================================================
SET search_path TO medislot, public;
SET ROLE reception_role;
SELECT appointment_id, patient_id, status
FROM appointments WHERE doctor_id = 7 AND starts_at = :slot;      -- 1 row: patient 4208
BEGIN;
UPDATE appointments SET status = 'cancelled', cancelled_at = now(), cancel_reason = 'other'
WHERE doctor_id = 7 AND starts_at = :slot AND status = 'booked';
COMMIT;
RESET ROLE;

-- Option for questions: repeat steps 1-2, then in step 3 use ROLLBACK instead of COMMIT.
-- Then editor B continues and its booking SUCCEEDS (the slot became free).
