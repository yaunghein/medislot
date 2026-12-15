-- Migration 001: add appointments.booking_channel ('app' / 'reception')
-- For a database that already runs the OLD schema (no booking_channel) with live bookings.
-- schema.sql already contains the end result, so a NEW database does not need this file.
--
-- Why not one ALTER TABLE ... ADD COLUMN ... NOT NULL?  (S12 AI pair block, D6 #9)
--   * fails on existing rows (they would be NULL)
--   * "fix" with UPDATE ... SET 'reception' + SET NOT NULL in one transaction:
--     labels every old row 'reception' (false), rewrites the whole table and holds an
--     ACCESS EXCLUSIVE lock (46 s on 1M rows: no bookings), and breaks the running app.
-- So: expand -> backfill -> contract. Each step can run while clinics are booking.

SET search_path = medislot, public;

-- =====================================================================
-- UP, step 1. EXPAND  (milliseconds; old app keeps working)
-- =====================================================================
BEGIN;
SET LOCAL lock_timeout = '3s';     -- give up instead of queueing behind long queries

ALTER TABLE appointments ADD COLUMN booking_channel TEXT;   -- nullable: no table rewrite

ALTER TABLE appointments
  ADD CONSTRAINT appointments_booking_channel_check
  CHECK (booking_channel IN ('app', 'reception', 'unknown')) NOT VALID;  -- new rows only, no scan

-- the database sets the channel from the role, so nobody can fake it
-- (reception and the app get no INSERT grant on this column; same idea as D6 #8)
CREATE FUNCTION appointment_set_channel() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  NEW.booking_channel := CASE current_user
    WHEN 'patient_app_role' THEN 'app'
    WHEN 'reception_role'   THEN 'reception'
    ELSE coalesce(NEW.booking_channel, 'unknown')
  END;
  RETURN NEW;
END $$;

CREATE TRIGGER appointments_set_channel
  BEFORE INSERT ON appointments
  FOR EACH ROW EXECUTE FUNCTION appointment_set_channel();
COMMIT;

-- =====================================================================
-- UP, step 2. BACKFILL  (old rows -> 'unknown': we really don't know the channel)
-- Batches of 10,000, one commit each, so bookings never wait long.
-- Run this block on its own (not inside BEGIN ... COMMIT).
-- =====================================================================
DO $$
DECLARE n int;
BEGIN
  LOOP
    UPDATE appointments SET booking_channel = 'unknown'
    WHERE appointment_id IN (
      SELECT appointment_id FROM appointments
      WHERE booking_channel IS NULL
      LIMIT 10000);
    GET DIAGNOSTICS n = ROW_COUNT;
    EXIT WHEN n = 0;
    COMMIT;
  END LOOP;
END $$;

-- =====================================================================
-- UP, step 3. CONTRACT  (well under a second)
-- =====================================================================
-- checks old rows while bookings continue (only a light lock)
ALTER TABLE appointments VALIDATE CONSTRAINT appointments_booking_channel_check;

-- SET NOT NULL normally scans the whole table under ACCESS EXCLUSIVE.
-- A validated CHECK (... IS NOT NULL) lets PostgreSQL skip that scan.
ALTER TABLE appointments
  ADD CONSTRAINT appointments_booking_channel_not_null
  CHECK (booking_channel IS NOT NULL) NOT VALID;
ALTER TABLE appointments VALIDATE CONSTRAINT appointments_booking_channel_not_null;
ALTER TABLE appointments ALTER COLUMN booking_channel SET NOT NULL;   -- no scan
ALTER TABLE appointments DROP CONSTRAINT appointments_booking_channel_not_null;  -- helper done

-- =====================================================================
-- DOWN (way back): removes only what this migration added; other data is never touched.
-- =====================================================================
-- BEGIN;
-- DROP TRIGGER  IF EXISTS appointments_set_channel ON appointments;
-- DROP FUNCTION IF EXISTS appointment_set_channel();
-- ALTER TABLE appointments DROP CONSTRAINT IF EXISTS appointments_booking_channel_not_null;
-- ALTER TABLE appointments DROP CONSTRAINT IF EXISTS appointments_booking_channel_check;
-- ALTER TABLE appointments DROP COLUMN IF EXISTS booking_channel;
-- COMMIT;
