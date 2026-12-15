#!/bin/bash
# MediSlot D4: concurrency tests for the critical write (two or more REAL database sessions at the same time).
#
# Use:   PSQL="psql -h localhost -U postgres -d postgres" ./04_two_session_test.sh
#        (Default: PSQL=psql. The user must be the owner of the medislot schema.)
# Needs: ../d2/04_schema.sql (the seed data is not necessary).
#
# Each psql call is a SEPARATE session (a separate database connection).
# The sessions act as reception_role (SET ROLE), as the real front desk does.
# The script makes its own test data (1 clinic, 1 doctor, 1 shift tomorrow, 25 patients) and removes it at the end.
# The output of one run is in 05_test_output.txt.

PSQL=${PSQL:-psql}
P() { $PSQL -X -q -v ON_ERROR_STOP=0 "$@"; }
label() { sed "s/^/[$1] /"; }

TOMORROW="((now() AT TIME ZONE 'Asia/Bangkok')::date + 1)"
at() { echo "(($TOMORROW + time '$1') AT TIME ZONE 'Asia/Bangkok')"; }   # a Bangkok time tomorrow

# one booking, as the front desk sends it (the database sets price, end time, booking time and status)
book_sql() {  # $1 = patient key (p1..p25), $2 = type code, $3 = time HH:MM
  echo "INSERT INTO medislot.appointments (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)
        SELECT (SELECT patient_id FROM medislot.patients WHERE email = 'd4-$1@test.example'),
               s.shift_id, s.doctor_id,
               (SELECT appointment_type_id FROM medislot.appointment_types WHERE type_code = '$2'),
               $(at $3)
        FROM medislot.shifts s JOIN medislot.doctors d USING (doctor_id)
        WHERE d.db_user = 'd4_test_doctor';"
}
count_sql() {  # active bookings of the test doctor at a time
  echo "SELECT count(*) AS active_bookings_at_$(echo $1 | tr -d :) FROM medislot.appointments a
        JOIN medislot.doctors d USING (doctor_id)
        WHERE d.db_user = 'd4_test_doctor' AND a.status <> 'cancelled'
          AND tstzrange(a.starts_at, a.ends_at) && tstzrange($(at $1), $(at $1) + interval '15 minutes');"
}
ts() { echo "SELECT to_char(clock_timestamp() AT TIME ZONE 'Asia/Bangkok', 'HH24:MI:SS.MS') AS \"$1\";"; }

cleanup() {
P <<'EOF'
-- remove the test data (as the owner; normal roles cannot delete)
DELETE FROM medislot.appointments WHERE doctor_id IN (SELECT doctor_id FROM medislot.doctors WHERE db_user = 'd4_test_doctor');
DELETE FROM medislot.shifts       WHERE doctor_id IN (SELECT doctor_id FROM medislot.doctors WHERE db_user = 'd4_test_doctor');
DELETE FROM medislot.clinics      WHERE name = 'D4 Test Clinic';
DELETE FROM medislot.doctors      WHERE db_user = 'd4_test_doctor';
DELETE FROM medislot.patients     WHERE email LIKE 'd4-%@test.example';
DROP SCHEMA IF EXISTS d4_naive CASCADE;
EOF
}

echo "=== SETUP: test clinic, doctor, shift tomorrow 08:00-16:00, 25 patients"
cleanup 2>/dev/null
P <<EOF
INSERT INTO medislot.doctors (full_name, specialty, license_no, db_user)
VALUES ('D4 Test Doctor', 'General practice', 'D4-TEST', 'd4_test_doctor');
INSERT INTO medislot.clinics (name, district, head_doctor_id)
SELECT 'D4 Test Clinic', 'Test', doctor_id FROM medislot.doctors WHERE db_user = 'd4_test_doctor';
INSERT INTO medislot.shifts (doctor_id, clinic_id, starts_at, ends_at)
SELECT d.doctor_id, c.clinic_id, $(at 08:00), $(at 16:00)
FROM medislot.doctors d, medislot.clinics c WHERE d.db_user = 'd4_test_doctor' AND c.name = 'D4 Test Clinic';
INSERT INTO medislot.patients (full_name, phone, email, date_of_birth)
SELECT 'D4 Patient ' || i, '+6680000' || lpad(i::text, 4, '0'), 'd4-p' || i || '@test.example', DATE '1990-01-01'
FROM generate_series(1, 25) AS i;
SELECT 'setup done' AS status;
EOF

# ---------------------------------------------------------------------------------------------
echo
echo "=== TEST 1: two sessions book the SAME slot (10:00). Session A commits."
echo "    Expected: B waits until A commits, then B fails (exclusion constraint). Exactly 1 booking."
( P <<EOF
SET ROLE reception_role;
BEGIN;
$(ts "A: begin")
$(book_sql p1 consultation 10:00)
$(ts "A: inserted, not committed yet; sleep 3 s")
SELECT pg_sleep(3);
COMMIT;
$(ts "A: committed")
EOF
) 2>&1 | label A &
sleep 1
( P <<EOF
SET ROLE reception_role;
$(ts "B: start insert (A holds the slot)")
$(book_sql p2 consultation 10:00)
$(ts "B: insert finished")
EOF
) 2>&1 | label B &
wait
P -c "$(count_sql 10:00)"

# ---------------------------------------------------------------------------------------------
echo
echo "=== TEST 2: two sessions book the SAME slot (11:00). Session A rolls back (for example, the patient leaves the desk)."
echo "    Expected: B waits, then B SUCCEEDS. Exactly 1 booking (from B)."
( P <<EOF
SET ROLE reception_role;
BEGIN;
$(book_sql p3 consultation 11:00)
$(ts "A: inserted, not committed yet; sleep 3 s")
SELECT pg_sleep(3);
ROLLBACK;
$(ts "A: rolled back")
EOF
) 2>&1 | label A &
sleep 1
( P <<EOF
SET ROLE reception_role;
$(ts "B: start insert")
$(book_sql p4 consultation 11:00)
$(ts "B: insert finished")
EOF
) 2>&1 | label B &
wait
P -c "$(count_sql 11:00)" -c "SELECT p.email AS booked_patient FROM medislot.appointments a JOIN medislot.patients p USING (patient_id)
  JOIN medislot.doctors d ON d.doctor_id = a.doctor_id WHERE d.db_user = 'd4_test_doctor' AND a.starts_at = $(at 11:00);"

# ---------------------------------------------------------------------------------------------
echo
echo "=== TEST 3: PARTIAL overlap at the same moment: A books a procedure 12:00-13:00, B a consultation at 12:30."
echo "    Expected: B waits, then fails. A UNIQUE (doctor_id, starts_at) does not stop this; EXCLUDE does."
( P <<EOF
SET ROLE reception_role;
BEGIN;
$(book_sql p5 procedure 12:00)
$(ts "A: procedure 12:00-13:00 inserted; sleep 3 s")
SELECT pg_sleep(3);
COMMIT;
$(ts "A: committed")
EOF
) 2>&1 | label A &
sleep 1
( P <<EOF
SET ROLE reception_role;
$(ts "B: start insert 12:30")
$(book_sql p6 consultation 12:30)
$(ts "B: insert finished")
EOF
) 2>&1 | label B &
wait
P -c "$(count_sql 12:30)"

# ---------------------------------------------------------------------------------------------
echo
echo "=== TEST 4: 20 sessions book the SAME slot (14:00) at the same moment (no sleep)."
echo "    Expected: exactly 1 success and 19 errors."
OUT=$(mktemp -d)
for i in $(seq 6 25); do      # 20 different patients: p6 ... p25
  ( P -c "SET ROLE reception_role" -c "$(book_sql p$i consultation 14:00)" > "$OUT/s$i.out" 2>&1 ) &
done
wait
ok=$(grep -L "ERROR" "$OUT"/s*.out | wc -l | tr -d ' ')
err=$(grep -l "ERROR" "$OUT"/s*.out | wc -l | tr -d ' ')
echo "sessions with success: $ok"
echo "sessions with error:   $err"
grep -h "ERROR" "$OUT"/s*.out | sed 's/^psql:[^E]*//' | sort | uniq -c
rm -rf "$OUT"
P -c "$(count_sql 14:00)"

# ---------------------------------------------------------------------------------------------
echo
echo "=== TEST 5: WHY an application check is not enough. A table WITHOUT the EXCLUDE constraint."
echo "    Each session: 1) SELECT: is the slot free?  2) wait 1 s  3) INSERT. Both sessions see 'free'."
echo "    Expected: 2 bookings for one slot (double booking). This is what the constraint prevents."
P <<'EOF'
CREATE SCHEMA d4_naive;
CREATE TABLE d4_naive.bookings (doctor_id int, patient text, starts_at timestamptz, ends_at timestamptz);
EOF
naive() {  # $1 = session name, $2 = isolation level
P <<EOF
BEGIN ISOLATION LEVEL $2;
SELECT '$1: free?' AS step, count(*) = 0 AS slot_is_free FROM d4_naive.bookings
 WHERE doctor_id = 1 AND tstzrange(starts_at, ends_at) && tstzrange($(at 10:00), $(at 10:15));
SELECT pg_sleep(1);
INSERT INTO d4_naive.bookings VALUES (1, '$1', $(at 10:00), $(at 10:15));
COMMIT;
$(ts "$1: end")
EOF
}
( naive A "READ COMMITTED" 2>&1 | label A ) &
( naive B "READ COMMITTED" 2>&1 | label B ) &
wait
P -c "SELECT count(*) AS bookings_for_one_slot FROM d4_naive.bookings;"

# ---------------------------------------------------------------------------------------------
echo
echo "=== TEST 6: the same check-then-insert, but with SERIALIZABLE isolation."
echo "    Expected: one session fails with a serialization error. This also works, but each caller must retry."
P -c "TRUNCATE d4_naive.bookings;"
( naive A SERIALIZABLE 2>&1 | label A ) &
( naive B SERIALIZABLE 2>&1 | label B ) &
wait
P -c "SELECT count(*) AS bookings_for_one_slot FROM d4_naive.bookings;"

# ---------------------------------------------------------------------------------------------
echo
echo "=== CLEANUP"
cleanup
echo "done"
