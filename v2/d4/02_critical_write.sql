-- MediSlot D4: the critical write
-- "Two patients book the same doctor's slot at the same moment. Exactly one must succeed."
--
-- The critical write is ONE INSERT statement. PostgreSQL runs each statement in a transaction.
-- The rule is in the schema (../d2/04_schema.sql), not in the application:
--
--   CONSTRAINT appointments_no_double_booking
--     EXCLUDE USING gist (doctor_id WITH =, tstzrange(starts_at, ends_at) WITH &&)
--     WHERE (status <> 'cancelled')
--
-- What PostgreSQL does when two sessions insert rows that overlap:
--   1. Session A inserts. The GiST index of the constraint gets the new row.
--   2. Session B inserts a row that overlaps. PostgreSQL finds the row of A in the index.
--      A did not commit yet, so B WAITS for A.
--   3a. A commits    -> B gets error 23P01 (exclusion_violation). B inserts nothing.
--   3b. A rolls back -> the row of A is gone. B continues, and B succeeds.
-- So exactly one booking succeeds. The application needs no lock and no check before the insert.

SET search_path TO medislot, public;

-- ---------------------------------------------------------------------
-- 1. The booking, as reception or the patient app sends it
--    (example values: patient 4208, doctor 7, the day after tomorrow at 10:00, consultation).
--    The role can send only these 5 columns. The database sets ends_at, price_thb, booked_at and status.
--    The application sends the values as query parameters ($1 ... $5), not as text in the SQL.
-- ---------------------------------------------------------------------
SET ROLE reception_role;

BEGIN;
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
SELECT 4208,                                          -- $1 patient
       s.shift_id,                                    -- the shift that contains the time
       s.doctor_id,                                   -- $2 doctor
       t.appointment_type_id,                         -- $3 type
       ((now() AT TIME ZONE 'Asia/Bangkok')::date + 2 + time '10:00') AT TIME ZONE 'Asia/Bangkok'   -- $4 start
FROM shifts s
JOIN appointment_types t ON t.type_code = 'consultation'
WHERE s.doctor_id = 7
  AND s.starts_at <= ((now() AT TIME ZONE 'Asia/Bangkok')::date + 2 + time '10:00') AT TIME ZONE 'Asia/Bangkok'
  AND s.ends_at   >  ((now() AT TIME ZONE 'Asia/Bangkok')::date + 2 + time '10:00') AT TIME ZONE 'Asia/Bangkok'
RETURNING appointment_id, starts_at, ends_at, price_thb, status;
-- If the result has 1 row: the booking is saved after COMMIT.
-- If the result has 0 rows: the doctor has no shift at that time.
-- If an error occurs:
--   23P01 appointments_no_double_booking  -> "This time is no longer free. Please select a different time."
--   23P01 appointments_no_patient_overlap -> "You already have an appointment at this time."
--   23514 (check_violation)               -> the time is outside the shift, or not on the 15-minute grid.
ROLLBACK;   -- this example does not keep the booking. A real booking uses COMMIT.

RESET ROLE;

-- ---------------------------------------------------------------------
-- 2. The other writes that change a slot are also safe
-- ---------------------------------------------------------------------
-- - Cancel: UPDATE ... SET status = 'cancelled'. The constraint ignores cancelled rows, so the slot is free again.
-- - Reschedule: reschedule_appointment() locks the old row (SELECT ... FOR UPDATE), cancels it, and inserts
--   the new row. The new row goes through the same EXCLUDE constraint. If it fails, the function undoes all steps.
-- - Two shifts of one doctor that overlap: EXCLUDE shifts_no_overlap. Same method.
