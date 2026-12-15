-- MediSlot D2: schema tests
-- Run this file after 04_schema.sql, as the database owner. It works on an empty or a seeded schema.
--   psql: psql -v ON_ERROR_STOP=1 -f 09_schema_tests.sql
--   DBeaver: run as a script (Alt+X).
-- Each test runs one SQL statement as one role and compares the result with the expected result.
-- All tests are in one DO block, so the script shows only 2 result tables.
-- The last two queries show each test and the total of PASS and FAIL.
-- All of the file is one transaction with ROLLBACK at the end: it leaves no data and no roles.
--
-- Expected results:
--   ok            the statement succeeds
--   rows:N        the statement changes N rows (row-level security can make N = 0)
--   value:X       the statement returns the value X
--   error:TEXT    the statement fails, and the error message contains TEXT

BEGIN;
SET LOCAL search_path TO medislot, public;

-- =====================================================================
-- 0. Test tools (removed by the ROLLBACK)
-- =====================================================================

CREATE TABLE test_ids (k TEXT PRIMARY KEY, id INT NOT NULL);
GRANT SELECT ON test_ids TO PUBLIC;

CREATE FUNCTION test_id(p_k TEXT) RETURNS INT
LANGUAGE sql STABLE AS $$ SELECT id FROM medislot.test_ids WHERE k = p_k $$;

-- a Bangkok day (0 = today, 1 = tomorrow, -1 = yesterday) and a Bangkok time
CREATE FUNCTION test_at(p_day INT, p_time TEXT) RETURNS TIMESTAMPTZ
LANGUAGE sql STABLE AS $$
  SELECT (((now() AT TIME ZONE 'Asia/Bangkok')::date + p_day) + p_time::time) AT TIME ZONE 'Asia/Bangkok'
$$;

CREATE FUNCTION test_type(p_code TEXT) RETURNS INT
LANGUAGE sql STABLE AS $$ SELECT appointment_type_id FROM medislot.appointment_types WHERE type_code = p_code $$;

CREATE TABLE test_results (
  no INT PRIMARY KEY, area TEXT, test TEXT, run_as TEXT, expected TEXT, got TEXT, pass BOOLEAN, message TEXT);

CREATE FUNCTION t(p_no INT, p_area TEXT, p_test TEXT, p_role TEXT, p_sql TEXT, p_expect TEXT)
RETURNS VOID LANGUAGE plpgsql AS $f$
DECLARE
  v_val  TEXT;
  v_rows BIGINT;
  v_got  TEXT;
  v_msg  TEXT;
  v_pass BOOLEAN;
BEGIN
  BEGIN
    IF p_role IS NOT NULL THEN EXECUTE format('SET ROLE %I', p_role); END IF;
    IF p_expect LIKE 'value:%' THEN
      EXECUTE p_sql INTO v_val;
      v_got := 'value:' || coalesce(v_val, 'NULL');
    ELSE
      EXECUTE p_sql;
      GET DIAGNOSTICS v_rows = ROW_COUNT;
      v_got := CASE WHEN p_expect LIKE 'rows:%' THEN 'rows:' || v_rows ELSE 'ok' END;
    END IF;
    EXECUTE 'RESET ROLE';
  EXCEPTION WHEN OTHERS THEN
    -- the error undoes this statement and also the SET ROLE
    v_got := 'error';
    v_msg := SQLERRM;
  END;

  IF p_expect LIKE 'error:%' THEN
    v_pass := v_got = 'error' AND v_msg ILIKE '%' || substr(p_expect, 7) || '%';
  ELSE
    v_pass := v_got = p_expect;
  END IF;

  INSERT INTO medislot.test_results VALUES
    (p_no, p_area, p_test, coalesce(p_role, 'owner'), p_expect, v_got, v_pass, v_msg);
END $f$;

-- =====================================================================
-- 1. Test data (as the owner)
-- =====================================================================

-- one database role for each test doctor; the current user must be a member to use SET ROLE
CREATE ROLE t_dr_a NOLOGIN;
CREATE ROLE t_dr_b NOLOGIN;
CREATE ROLE t_dr_h NOLOGIN;
GRANT doctor_role TO t_dr_a, t_dr_b, t_dr_h;
GRANT t_dr_a, t_dr_b, t_dr_h, reception_role, analyst_role, patient_app_role TO CURRENT_USER;

WITH d AS (
  INSERT INTO doctors (full_name, specialty, license_no, db_user) VALUES
    ('Test Doctor A',    'General practice', 'T-0001', 't_dr_a'),
    ('Test Doctor B',    'General practice', 'T-0002', 't_dr_b'),
    ('Test Head Doctor', 'General practice', 'T-0003', 't_dr_h')
  RETURNING db_user, doctor_id)
INSERT INTO test_ids SELECT replace(db_user, 't_', ''), doctor_id FROM d;   -- dr_a, dr_b, dr_h

-- clinic 1: head = H. Clinic 2: head = B.
WITH c AS (
  INSERT INTO clinics (name, district, head_doctor_id) VALUES
    ('Test Clinic 1', 'Test district', test_id('dr_h')),
    ('Test Clinic 2', 'Test district', test_id('dr_b'))
  RETURNING name, clinic_id)
INSERT INTO test_ids SELECT CASE name WHEN 'Test Clinic 1' THEN 'c1' ELSE 'c2' END, clinic_id FROM c;

WITH p AS (
  INSERT INTO patients (full_name, phone, email, date_of_birth) VALUES
    ('Test Patient 1', '+66810000001', 'p1@test.example', '1990-01-01'),
    ('Test Patient 2', '+66810000002', NULL,              '1985-05-05'),
    ('Test Patient 3', '+66810000003', NULL,              '2000-10-10')
  RETURNING full_name, patient_id)
INSERT INTO test_ids SELECT 'p' || right(full_name, 1), patient_id FROM p;   -- p1, p2, p3

INSERT INTO shifts (doctor_id, clinic_id, starts_at, ends_at) VALUES
  (test_id('dr_a'), test_id('c1'), test_at(1, '08:00'),  test_at(1, '16:00')),
  (test_id('dr_b'), test_id('c2'), test_at(1, '08:00'),  test_at(1, '16:00')),
  (test_id('dr_a'), test_id('c1'), test_at(-1, '08:00'), test_at(-1, '16:00'));
INSERT INTO test_ids
SELECT CASE WHEN doctor_id = test_id('dr_b') THEN 's_b_tom'
            WHEN starts_at > now()           THEN 's_a_tom'
            ELSE 's_a_past' END, shift_id
FROM shifts WHERE doctor_id IN (test_id('dr_a'), test_id('dr_b'));

-- two past appointments with doctor A (yesterday). The owner sets booked_at, because it is in the past.
INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at, booked_at) VALUES
  (test_id('p1'), test_id('s_a_past'), test_id('dr_a'), test_type('consultation'), test_at(-1, '09:00'), test_at(-2, '09:00')),
  (test_id('p2'), test_id('s_a_past'), test_id('dr_a'), test_type('consultation'), test_at(-1, '10:00'), test_at(-2, '10:00'));
INSERT INTO test_ids
SELECT CASE patient_id WHEN test_id('p1') THEN 'ap_past1' ELSE 'ap_past2' END, appointment_id
FROM appointments WHERE shift_id = test_id('s_a_past');
UPDATE appointments SET status = 'completed' WHERE appointment_id = test_id('ap_past1');

-- =====================================================================
-- 2. Tests
-- =====================================================================

DO $tests$
BEGIN

-- ---- A. Bookings and the critical write ------------------------------
PERFORM t(1, 'A. bookings', 'reception books P1 with doctor A tomorrow 10:00, procedure (60 min)', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p1'), test_id('s_a_tom'), test_id('dr_a'), test_type('procedure'), test_at(1, '10:00'))$$, 'ok');
INSERT INTO test_ids SELECT 'ap1', appointment_id FROM appointments
WHERE doctor_id = test_id('dr_a') AND starts_at = test_at(1, '10:00');

PERFORM t(2, 'A. bookings', 'partial overlap: P2 with doctor A at 10:15 (inside the 10:00-11:00 procedure)', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p2'), test_id('s_a_tom'), test_id('dr_a'), test_type('consultation'), test_at(1, '10:15'))$$,
  'error:appointments_no_double_booking');

PERFORM t(3, 'A. bookings', 'back to back: P2 with doctor A at 11:00', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p2'), test_id('s_a_tom'), test_id('dr_a'), test_type('consultation'), test_at(1, '11:00'))$$, 'ok');
INSERT INTO test_ids SELECT 'ap2', appointment_id FROM appointments
WHERE doctor_id = test_id('dr_a') AND starts_at = test_at(1, '11:00');

PERFORM t(4, 'A. bookings', 'patient overlap: P1 with doctor B at 10:30 (P1 is with doctor A then)', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p1'), test_id('s_b_tom'), test_id('dr_b'), test_type('consultation'), test_at(1, '10:30'))$$,
  'error:appointments_no_patient_overlap');

PERFORM t(5, 'A. bookings', 'outside the shift: check-up 15:45-16:15, the shift ends at 16:00', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p3'), test_id('s_a_tom'), test_id('dr_a'), test_type('checkup'), test_at(1, '15:45'))$$,
  'error:outside shift');

PERFORM t(6, 'A. bookings', 'start 12:07 is not on the 15-minute grid', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p3'), test_id('s_a_tom'), test_id('dr_a'), test_type('consultation'), test_at(1, '12:07'))$$,
  'error:appointments_on_15_min_grid');

PERFORM t(7, 'A. bookings', 'shift of doctor A, but doctor_id of doctor B', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p3'), test_id('s_a_tom'), test_id('dr_b'), test_type('consultation'), test_at(1, '12:00'))$$,
  'error:foreign key');

PERFORM t(8, 'A. bookings', 'reception sends a price (0 THB)', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at, price_thb)
    VALUES (test_id('p3'), test_id('s_a_tom'), test_id('dr_a'), test_type('procedure'), test_at(1, '12:00'), 0)$$,
  'error:permission denied');

PERFORM t(9, 'A. bookings', 'a new appointment with status completed (even as the owner)', NULL,
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at, status)
    VALUES (test_id('p3'), test_id('s_a_tom'), test_id('dr_a'), test_type('consultation'), test_at(1, '12:00'), 'completed')$$,
  'error:must have status booked');

PERFORM t(10, 'A. bookings', 'cancel without a reason', 'reception_role',
  $$UPDATE appointments SET status = 'cancelled', cancelled_at = now() WHERE appointment_id = test_id('ap2')$$,
  'error:check constraint');

PERFORM t(11, 'A. bookings', 'cancel with a reason', 'reception_role',
  $$UPDATE appointments SET status = 'cancelled', cancelled_at = now(), cancel_reason = 'patient_request'
    WHERE appointment_id = test_id('ap2')$$, 'rows:1');

PERFORM t(12, 'A. bookings', 'P3 books the slot that the cancellation freed (11:00)', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p3'), test_id('s_a_tom'), test_id('dr_a'), test_type('consultation'), test_at(1, '11:00'))$$, 'ok');
INSERT INTO test_ids SELECT 'ap3', appointment_id FROM appointments
WHERE patient_id = test_id('p3') AND starts_at = test_at(1, '11:00');

PERFORM t(13, 'A. bookings', 'status completed -> cancelled (completed is final)', NULL,
  $$UPDATE appointments SET status = 'cancelled', cancelled_at = booked_at, cancel_reason = 'other'
    WHERE appointment_id = test_id('ap_past1')$$, 'error:already completed');

PERFORM t(14, 'A. bookings', 'doctor A marks a future appointment as no-show', 't_dr_a',
  $$UPDATE appointments SET status = 'no_show' WHERE appointment_id = test_id('ap3')$$,
  'error:has not started yet');

PERFORM t(15, 'A. bookings', 'reception moves an appointment (UPDATE starts_at)', 'reception_role',
  $$UPDATE appointments SET starts_at = test_at(1, '12:00') WHERE appointment_id = test_id('ap3')$$,
  'error:permission denied');

PERFORM t(16, 'A. bookings', 'reception deletes an appointment', 'reception_role',
  $$DELETE FROM appointments WHERE appointment_id = test_id('ap3')$$, 'error:permission denied');

-- ---- B. Reschedule ----------------------------------------------------
PERFORM t(17, 'B. reschedule', 'reception reschedules P1 from 10:00 to 13:00', 'reception_role',
  $$SELECT reschedule_appointment(test_id('ap1'), test_at(1, '13:00'))$$, 'ok');
INSERT INTO test_ids SELECT 'ap1_new', rescheduled_to_id FROM appointments WHERE appointment_id = test_id('ap1');

PERFORM t(18, 'B. reschedule', 'the old appointment: cancelled, real cause kept, link set', NULL,
  $$SELECT status || ',' || cancel_reason || ',' || (rescheduled_to_id IS NOT NULL)
    FROM appointments WHERE appointment_id = test_id('ap1')$$, 'value:cancelled,patient_request,true');

PERFORM t(19, 'B. reschedule', 'reschedule the same old appointment again', 'reception_role',
  $$SELECT reschedule_appointment(test_id('ap1'), test_at(1, '14:00'))$$, 'error:not a booked appointment');

PERFORM t(20, 'B. reschedule', 'reschedule P3 into a time that overlaps (13:15)', 'reception_role',
  $$SELECT reschedule_appointment(test_id('ap3'), test_at(1, '13:15'))$$, 'error:appointments_no_double_booking');

PERFORM t(21, 'B. reschedule', 'after the failed reschedule, the old appointment is still booked', NULL,
  $$SELECT status FROM appointments WHERE appointment_id = test_id('ap3')$$, 'value:booked');

-- ---- C. Shifts --------------------------------------------------------
PERFORM t(22, 'C. shifts', 'doctor A in two shifts at the same time (two clinics)', NULL,
  $$INSERT INTO shifts (doctor_id, clinic_id, starts_at, ends_at)
    VALUES (test_id('dr_a'), test_id('c2'), test_at(1, '15:00'), test_at(1, '18:00'))$$, 'error:shifts_no_overlap');

PERFORM t(23, 'C. shifts', 'shifts that touch at the SAME clinic (08-16 + 16-18)', NULL,
  $$INSERT INTO shifts (doctor_id, clinic_id, starts_at, ends_at)
    VALUES (test_id('dr_a'), test_id('c1'), test_at(1, '16:00'), test_at(1, '18:00'))$$, 'error:shifts_merge_same_clinic');

PERFORM t(24, 'C. shifts', 'shifts that touch at ANOTHER clinic (16-18 at clinic 2)', NULL,
  $$INSERT INTO shifts (doctor_id, clinic_id, starts_at, ends_at)
    VALUES (test_id('dr_a'), test_id('c2'), test_at(1, '16:00'), test_at(1, '18:00'))$$, 'ok');

PERFORM t(25, 'C. shifts', 'shift starts at 09:10 (not on the grid)', NULL,
  $$INSERT INTO shifts (doctor_id, clinic_id, starts_at, ends_at)
    VALUES (test_id('dr_a'), test_id('c2'), test_at(2, '09:10'), test_at(2, '12:00'))$$, 'error:shifts_on_15_min_grid');

-- ---- D. Doctors change only their own appointments ---------------------
PERFORM t(26, 'D. doctor RLS', 'doctor B marks doctor A''s appointment as no-show', 't_dr_b',
  $$UPDATE appointments SET status = 'no_show' WHERE appointment_id = test_id('ap_past2')$$, 'rows:0');

PERFORM t(27, 'D. doctor RLS', 'doctor A marks own past appointment as no-show', 't_dr_a',
  $$UPDATE appointments SET status = 'no_show' WHERE appointment_id = test_id('ap_past2')$$, 'rows:1');

-- ---- E. Medical notes (the twist) --------------------------------------
PERFORM t(28, 'E. notes', 'doctor A writes a note on own completed visit', 't_dr_a',
  $$INSERT INTO medical_notes (appointment_id, body) VALUES (test_id('ap_past1'), 'Mild fever. Rest and fluids.')$$, 'ok');

PERFORM t(29, 'E. notes', 'doctor B writes a note on doctor A''s appointment', 't_dr_b',
  $$INSERT INTO medical_notes (appointment_id, body) VALUES (test_id('ap_past1'), 'Fake note')$$,
  'error:row-level security');

PERFORM t(30, 'E. notes', 'doctor A writes a note on own CANCELLED appointment', 't_dr_a',
  $$INSERT INTO medical_notes (appointment_id, body) VALUES (test_id('ap1'), 'Note on a cancelled visit')$$,
  'error:row-level security');

PERFORM t(31, 'E. notes', 'doctor A sends a note date (backdate)', 't_dr_a',
  $$INSERT INTO medical_notes (appointment_id, body, written_at) VALUES (test_id('ap_past1'), 'Old note', now() - interval '1 year')$$,
  'error:permission denied');

PERFORM t(32, 'E. notes', 'doctor B (does not treat P1) reads P1''s notes', 't_dr_b',
  $$SELECT count(*) FROM medical_notes WHERE appointment_id = test_id('ap_past1')$$, 'value:0');

PERFORM t(33, 'E. notes', 'reception books P1 with doctor B tomorrow 14:00', 'reception_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p1'), test_id('s_b_tom'), test_id('dr_b'), test_type('consultation'), test_at(1, '14:00'))$$, 'ok');
INSERT INTO test_ids SELECT 'ap_p1_b', appointment_id FROM appointments
WHERE doctor_id = test_id('dr_b') AND starts_at = test_at(1, '14:00');

PERFORM t(34, 'E. notes', 'doctor B now treats P1 (future booking) and reads the note', 't_dr_b',
  $$SELECT count(*) FROM medical_notes WHERE appointment_id = test_id('ap_past1')$$, 'value:1');

PERFORM t(35, 'E. notes', 'doctor B edits doctor A''s note', 't_dr_b',
  $$UPDATE medical_notes SET body = 'Changed by B' WHERE appointment_id = test_id('ap_past1')$$, 'rows:0');

PERFORM t(36, 'E. notes', 'head doctor of clinic 1 reads the note', 't_dr_h',
  $$SELECT count(*) FROM medical_notes WHERE appointment_id = test_id('ap_past1')$$, 'value:1');

PERFORM t(37, 'E. notes', 'head doctor of clinic 1 edits the note', 't_dr_h',
  $$UPDATE medical_notes SET body = 'Changed by head' WHERE appointment_id = test_id('ap_past1')$$, 'rows:0');

PERFORM t(38, 'E. notes', 'the author (doctor A) edits the note', 't_dr_a',
  $$UPDATE medical_notes SET body = 'Mild fever. Rest, fluids, paracetamol.' WHERE appointment_id = test_id('ap_past1')$$, 'rows:1');

PERFORM t(39, 'E. notes', 'the old text is in the history, with the real editor', NULL,
  $$SELECT changed_by || ': ' || old_body FROM medical_note_versions v
    JOIN medical_notes n USING (note_id) WHERE n.appointment_id = test_id('ap_past1')$$,
  'value:t_dr_a: Mild fever. Rest and fluids.');

PERFORM t(40, 'E. notes', 'doctor A reads the history table', 't_dr_a',
  $$SELECT count(*) FROM medical_note_versions$$, 'error:permission denied');

PERFORM t(41, 'E. notes', 'doctor A adds a fake history entry', 't_dr_a',
  $$INSERT INTO medical_note_versions (note_id, old_body)
    SELECT note_id, 'Fake old text' FROM medical_notes WHERE appointment_id = test_id('ap_past1')$$,
  'error:row-level security');

PERFORM t(42, 'E. notes', 'doctor A deletes a note', 't_dr_a',
  $$DELETE FROM medical_notes WHERE appointment_id = test_id('ap_past1')$$, 'error:permission denied');

PERFORM t(43, 'E. notes', 'reception reads notes', 'reception_role',
  $$SELECT count(*) FROM medical_notes$$, 'error:permission denied');

PERFORM t(44, 'E. notes', 'analyst reads notes', 'analyst_role',
  $$SELECT count(*) FROM medical_notes$$, 'error:permission denied');

-- ---- F. Patients and clinics -------------------------------------------
PERFORM t(45, 'F. patients', 'analyst reads phone numbers', 'analyst_role',
  $$SELECT phone FROM patients LIMIT 1$$, 'error:permission denied');

PERFORM t(46, 'F. patients', 'analyst counts patients (id and registration time only)', 'analyst_role',
  $$SELECT (count(patient_id) > 0)::text FROM patients$$, 'value:true');

PERFORM t(47, 'F. patients', 'same email in different case (P1@Test.Example)', 'reception_role',
  $$INSERT INTO patients (full_name, phone, email, date_of_birth)
    VALUES ('Copy of P1', '+66810000009', 'P1@Test.Example', '1990-01-01')$$, 'error:patients_email_lower_key');

PERFORM t(48, 'F. patients', 'phone not in E.164 format (0812345678)', 'reception_role',
  $$INSERT INTO patients (full_name, phone, date_of_birth) VALUES ('Bad Phone', '0812345678', '1990-01-01')$$,
  'error:check constraint');

PERFORM t(49, 'F. patients', 'a clinic without a head doctor', NULL,
  $$INSERT INTO clinics (name, district) VALUES ('Test Clinic 3', 'Test district')$$, 'error:null value');

PERFORM t(50, 'F. patients', 'one doctor is head of two clinics', NULL,
  $$INSERT INTO clinics (name, district, head_doctor_id) VALUES ('Test Clinic 3', 'Test district', test_id('dr_h'))$$,
  'error:clinics_head_doctor_id_key');

-- ---- G. Payments --------------------------------------------------------
PERFORM t(51, 'G. payments', 'a failed card attempt', 'reception_role',
  $$INSERT INTO payments (appointment_id, method, status) VALUES (test_id('ap_past1'), 'card', 'failed')$$, 'ok');

PERFORM t(52, 'G. payments', 'the payment after the failed attempt', 'reception_role',
  $$INSERT INTO payments (appointment_id, method, status) VALUES (test_id('ap_past1'), 'cash', 'paid')$$, 'ok');

PERFORM t(53, 'G. payments', 'the database sets the amount = the booked price', NULL,
  $$SELECT amount_thb::text FROM payments WHERE appointment_id = test_id('ap_past1') AND status = 'paid'$$,
  'value:800.00');

PERFORM t(54, 'G. payments', 'pay the same visit two times', 'reception_role',
  $$INSERT INTO payments (appointment_id, method, status) VALUES (test_id('ap_past1'), 'qr', 'paid')$$,
  'error:payments_one_paid_per_appointment');

PERFORM t(55, 'G. payments', 'charge a no-show', 'reception_role',
  $$INSERT INTO payments (appointment_id, method, status) VALUES (test_id('ap_past2'), 'cash', 'paid')$$,
  'error:not completed');

PERFORM t(56, 'G. payments', 'reception types an amount', 'reception_role',
  $$INSERT INTO payments (appointment_id, method, status, amount_thb) VALUES (test_id('ap_past1'), 'cash', 'refunded', 1)$$,
  'error:permission denied');

PERFORM t(57, 'G. payments', 'refund the visit', 'reception_role',
  $$INSERT INTO payments (appointment_id, method, status) VALUES (test_id('ap_past1'), 'cash', 'refunded')$$, 'ok');

PERFORM t(58, 'G. payments', 'refund the visit two times', 'reception_role',
  $$INSERT INTO payments (appointment_id, method, status) VALUES (test_id('ap_past1'), 'cash', 'refunded')$$,
  'error:payments_one_refund_per_appointment');

PERFORM t(59, 'G. payments', 'reception changes a payment', 'reception_role',
  $$UPDATE payments SET method = 'qr' WHERE appointment_id = test_id('ap_past1')$$, 'error:permission denied');

PERFORM t(60, 'G. payments', 'a doctor reads payments', 't_dr_a',
  $$SELECT count(*) FROM payments$$, 'error:permission denied');

-- ---- H. Patient app (logged in as P2) -------------------------------------
PERFORM set_config('app.patient_id', test_id('p2')::text, false);

PERFORM t(61, 'H. patient app', 'the app sees no appointment of another patient', 'patient_app_role',
  $$SELECT count(*) FROM appointments WHERE patient_id <> test_id('p2')$$, 'value:0');

PERFORM t(62, 'H. patient app', 'the app sees all appointments of P2 (1 cancelled, 1 no-show)', 'patient_app_role',
  $$SELECT count(*) FROM appointments$$, 'value:2');

PERFORM t(63, 'H. patient app', 'the app books for another patient (P3)', 'patient_app_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p3'), test_id('s_a_tom'), test_id('dr_a'), test_type('consultation'), test_at(1, '12:00'))$$,
  'error:row-level security');

PERFORM t(64, 'H. patient app', 'the app books for P2 at 12:00', 'patient_app_role',
  $$INSERT INTO appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (test_id('p2'), test_id('s_a_tom'), test_id('dr_a'), test_type('consultation'), test_at(1, '12:00'))$$, 'ok');
INSERT INTO test_ids SELECT 'ap_app', appointment_id FROM appointments
WHERE patient_id = test_id('p2') AND starts_at = test_at(1, '12:00');

PERFORM t(65, 'H. patient app', 'the app cancels own booking', 'patient_app_role',
  $$UPDATE appointments SET status = 'cancelled', cancelled_at = now(), cancel_reason = 'patient_request'
    WHERE appointment_id = test_id('ap_app')$$, 'rows:1');

PERFORM t(66, 'H. patient app', 'the app cancels the booking of P1', 'patient_app_role',
  $$UPDATE appointments SET status = 'cancelled', cancelled_at = now(), cancel_reason = 'patient_request'
    WHERE appointment_id = test_id('ap_p1_b')$$, 'rows:0');

PERFORM t(67, 'H. patient app', 'P2 has no notes, so the app sees 0 notes', 'patient_app_role',
  $$SELECT count(*) FROM medical_notes$$, 'value:0');

PERFORM t(68, 'H. patient app', 'the app reads the licence numbers of doctors', 'patient_app_role',
  $$SELECT license_no FROM doctors LIMIT 1$$, 'error:permission denied');

PERFORM t(69, 'H. patient app', 'free_slots(): 11:00 is booked (P3), so it is not free', 'patient_app_role',
  $$SELECT count(*) FROM free_slots(test_id('dr_a'), (now() AT TIME ZONE 'Asia/Bangkok')::date + 1, 'consultation')
    WHERE slot_start = test_at(1, '11:00')$$, 'value:0');

PERFORM t(70, 'H. patient app', 'free_slots(): 10:00 is free again after the reschedule', 'patient_app_role',
  $$SELECT count(*) FROM free_slots(test_id('dr_a'), (now() AT TIME ZONE 'Asia/Bangkok')::date + 1, 'consultation')
    WHERE slot_start = test_at(1, '10:00')$$, 'value:1');

PERFORM t(71, 'H. patient app', 'free_slots(): a procedure at 12:30 overlaps 13:00-14:00, so it is not free', 'patient_app_role',
  $$SELECT count(*) FROM free_slots(test_id('dr_a'), (now() AT TIME ZONE 'Asia/Bangkok')::date + 1, 'procedure')
    WHERE slot_start = test_at(1, '12:30')$$, 'value:0');

PERFORM t(72, 'H. patient app', 'free_slots(): yesterday has no free slots (past times)', 'patient_app_role',
  $$SELECT count(*) FROM free_slots(test_id('dr_a'), (now() AT TIME ZONE 'Asia/Bangkok')::date - 1, 'consultation')$$,
  'value:0');

-- now logged in as P1
PERFORM set_config('app.patient_id', test_id('p1')::text, false);

PERFORM t(73, 'H. patient app', 'P1 reads own note', 'patient_app_role',
  $$SELECT count(*) FROM medical_notes$$, 'value:1');

PERFORM t(74, 'H. patient app', 'P1 edits own note', 'patient_app_role',
  $$UPDATE medical_notes SET body = 'I changed this'$$, 'error:permission denied');

PERFORM t(75, 'H. patient app', 'P1 reschedules own appointment (13:00 -> 15:00)', 'patient_app_role',
  $$SELECT reschedule_appointment(test_id('ap1_new'), test_at(1, '15:00'))$$, 'ok');

PERFORM t(76, 'H. patient app', 'the link of the app reschedule is saved', NULL,
  $$SELECT (rescheduled_to_id IS NOT NULL)::text FROM appointments WHERE appointment_id = test_id('ap1_new')$$, 'value:true');

-- not logged in
PERFORM set_config('app.patient_id', '', false);

PERFORM t(77, 'H. patient app', 'without app.patient_id the app sees nothing', 'patient_app_role',
  $$SELECT count(*) FROM appointments$$, 'value:0');

-- ---- I. A session without the medislot search_path (as a real application connects) ----
-- The SQL uses full names (medislot.appointments). The triggers and RLS functions must still work.
PERFORM set_config('search_path', 'public', true);

PERFORM medislot.t(78, 'I. no search_path', 'reception books without the medislot search_path (triggers must work)', 'reception_role',
  $$INSERT INTO medislot.appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
    VALUES (medislot.test_id('p3'), medislot.test_id('s_a_tom'), medislot.test_id('dr_a'),
            medislot.test_type('checkup'), medislot.test_at(1, '09:00'))$$, 'ok');

PERFORM medislot.t(79, 'I. no search_path', 'doctor B reads the note without the medislot search_path (RLS must work)', 't_dr_b',
  $$SELECT count(*) FROM medislot.medical_notes WHERE appointment_id = medislot.test_id('ap_past1')$$, 'value:1');

PERFORM set_config('search_path', 'medislot, public', true);

END $tests$;

-- =====================================================================
-- 3. Results
-- =====================================================================

SELECT no, area, test, run_as, expected, got,
       CASE WHEN pass THEN 'PASS' ELSE 'FAIL' END AS result,
       message
FROM test_results
ORDER BY no;

SELECT count(*) FILTER (WHERE pass)     AS passed,
       count(*) FILTER (WHERE NOT pass) AS failed,
       count(*)                         AS total
FROM test_results;

ROLLBACK;
