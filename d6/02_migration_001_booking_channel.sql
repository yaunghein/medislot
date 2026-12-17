-- Migration 001: add appointments.booking_channel ('app' / 'reception'). Evidence for D6 entry 9.
-- It is for a database that already has the OLD schema (no booking_channel) and live bookings.
-- This is an EXERCISE (S12 AI pair block). The final schema (../d2/04_schema.sql) does NOT have this column.
--
-- Why not one ALTER TABLE ... ADD COLUMN ... NOT NULL? (S12 AI pair block, D6 entry 9)
--   * it fails on the existing rows (they get NULL)
--   * the AI "fix" was UPDATE ... SET 'reception' + SET NOT NULL in one transaction. It gives
--     the wrong value 'reception' to all old rows, writes the full table again, and holds an
--     ACCESS EXCLUSIVE lock (46 s on 1M rows: no bookings in this time). It also stops the running app.
-- So: expand -> backfill -> contract. Each step can run while the clinics take bookings.

SET search_path = medislot, public;

-- =====================================================================
-- UP, step 1. EXPAND (milliseconds; the old app continues to work)
-- =====================================================================
BEGIN;
SET LOCAL lock_timeout = '3s';   -- stop, and do not wait behind long queries

ALTER TABLE appointments ADD COLUMN booking_channel TEXT;   -- NULL permitted: PostgreSQL does not write the table again

ALTER TABLE appointments
  ADD CONSTRAINT appointments_booking_channel_check
  CHECK (booking_channel IN ('app', 'reception', 'unknown')) NOT VALID;   -- only new rows, no scan

-- the database sets the channel from the role, so nobody can give a false value
-- (reception and the app get no INSERT grant on this column; same idea as D6 entry 8)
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
-- UP, step 2. BACKFILL (old rows -> 'unknown': we do not know their channel)
-- Batches of 10,000 rows, one commit for each batch, so bookings do not wait long.
-- Run this block alone (not inside BEGIN ... COMMIT).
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
-- UP, step 3. CONTRACT (less than one second)
-- =====================================================================
-- checks the old rows while bookings continue (only a light lock)
ALTER TABLE appointments VALIDATE CONSTRAINT appointments_booking_channel_check;

-- SET NOT NULL usually reads the full table under an ACCESS EXCLUSIVE lock.
-- A validated CHECK (... IS NOT NULL) lets PostgreSQL skip that scan.
ALTER TABLE appointments
  ADD CONSTRAINT appointments_booking_channel_not_null
  CHECK (booking_channel IS NOT NULL) NOT VALID;
ALTER TABLE appointments VALIDATE CONSTRAINT appointments_booking_channel_not_null;
ALTER TABLE appointments ALTER COLUMN booking_channel SET NOT NULL;   -- no scan
ALTER TABLE appointments DROP CONSTRAINT appointments_booking_channel_not_null;   -- the helper is not necessary now

-- =====================================================================
-- DOWN (the way back): removes only the objects of this migration. It does not change other data.
-- =====================================================================
-- BEGIN;
-- DROP TRIGGER  IF EXISTS appointments_set_channel ON appointments;
-- DROP FUNCTION IF EXISTS appointment_set_channel();
-- ALTER TABLE appointments DROP CONSTRAINT IF EXISTS appointments_booking_channel_not_null;
-- ALTER TABLE appointments DROP CONSTRAINT IF EXISTS appointments_booking_channel_check;
-- ALTER TABLE appointments DROP COLUMN IF EXISTS booking_channel;
-- COMMIT;
