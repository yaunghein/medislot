# D2. Rules and constraints

This file shows how the database enforces each rule. The "Tests" column gives the test numbers in `09_schema_tests.sql`. The results are in `10_schema_test_results.txt`.

## 1. The 10 business rules from D1

| # | Rule (D1) | Enforced by | Tests |
|---|---|---|---|
| 1 | **A doctor is never double-booked** (critical write) | `EXCLUDE appointments_no_double_booking` (doctor `=`, time range `&&`, not cancelled) | 2, 3, 12, 20 |
| 2 | A patient is never in two appointments that overlap | `EXCLUDE appointments_no_patient_overlap` | 4 |
| 3 | An appointment is inside a shift of its doctor, on a 15-minute mark | Composite FK `(shift_id, doctor_id)`, trigger `appointment_fill_and_check`, `CHECK appointments_on_15_min_grid` | 5, 6, 7 |
| 4 | A doctor never works two shifts that overlap | `EXCLUDE shifts_no_overlap`, `EXCLUDE shifts_merge_same_clinic`, `CHECK shifts_on_15_min_grid` | 22–25 |
| 5 | The status moves only forward | Trigger `appointment_status_rules`, `CHECK` on cancel time | 9, 13, 14 |
| 6 | A reschedule cancels with the real cause and links to the new appointment | `reschedule_appointment()`, `rescheduled_to_id` (UNIQUE FK), status trigger | 17–21, 75, 76 |
| 7 | Each clinic has exactly one head doctor | `clinics.head_doctor_id NOT NULL UNIQUE` | 49, 50 |
| 8 | Only the doctors who treat the patient, the head doctor and the patient read a note. Only the author edits it | `GRANT` + RLS on `medical_notes` (`08_access_control.md`) | 28–44, 73, 74 |
| 9 | Only completed visits are charged, at the booked price, paid and refunded one time at most | Trigger `payment_rules`, partial unique indexes, column `GRANT` | 51–59 |
| 10 | Nobody deletes data | No role has `DELETE`. All FKs are `ON DELETE RESTRICT` | 16, 42 |

Tests 78 and 79 check that the triggers and RLS also work when a session does not use `SET search_path` (as a real application connects).

## 2. All constraints by table

### `appointments` (the main table)

| Constraint | Type | Rule |
|---|---|---|
| `appointment_id` | PK | Identity |
| `patient_id`, `appointment_type_id` | FK, NOT NULL | Must exist |
| `(shift_id, doctor_id)` → `shifts (shift_id, doctor_id)` | Composite FK | The doctor is the doctor of the shift |
| `rescheduled_to_id` → `appointments` | FK, UNIQUE | One replacement for one old appointment |
| `status` | CHECK | `booked`, `completed`, `cancelled`, `no_show` |
| `cancel_reason` | CHECK | `patient_request`, `doctor_unavailable`, `other` |
| `price_thb >= 0` | CHECK | No negative price |
| `ends_at > starts_at` | CHECK | Valid range |
| `booked_at <= starts_at` | CHECK | Booked before the visit |
| `appointments_on_15_min_grid` | CHECK | Start time is 10:00, 10:15, ... |
| `cancelled_at` between `booked_at` and `starts_at` | CHECK | Cancel after booking and before the visit |
| `(status = 'cancelled') = (cancelled_at IS NOT NULL)` | CHECK | Cancel time only when cancelled |
| `(status = 'cancelled') = (cancel_reason IS NOT NULL)` | CHECK | Cancel reason only when cancelled |
| `rescheduled_to_id IS NULL OR status = 'cancelled'` | CHECK | Only a cancelled appointment has a replacement |
| `rescheduled_to_id <> appointment_id` | CHECK | Not its own replacement |
| `appointments_no_double_booking` | EXCLUDE | Rule 1 |
| `appointments_no_patient_overlap` | EXCLUDE | Rule 2 |

### Other tables

| Table | Constraints |
|---|---|
| `clinics` | PK; `name` UNIQUE; `head_doctor_id` NOT NULL UNIQUE FK; name and district CHECK |
| `doctors` | PK; `license_no` UNIQUE; `db_user` UNIQUE + CHECK (role name); name and specialty CHECK |
| `patients` | PK; phone CHECK (E.164); email CHECK + unique index on `lower(email)`; `date_of_birth >= 1900-01-01`; name CHECK |
| `appointment_types` | PK; `type_code` UNIQUE + CHECK; `duration_min IN (15, 30, 60)`; `price_thb >= 0` |
| `shifts` | PK; FKs to doctor and clinic; `ends_at > starts_at`; `shifts_on_15_min_grid`; UNIQUE `(shift_id, doctor_id)`; 2 EXCLUDE |
| `medical_notes` | PK; FK to appointment; body not empty |
| `medical_note_versions` | PK; FK to note; `changed_by` default `current_user` |
| `payments` | PK; FK to appointment; method CHECK; `amount_thb > 0`; status CHECK; 2 partial unique indexes |

## 3. Triggers

| Trigger | When | What it does |
|---|---|---|
| `appointments_fill_and_check` | Before insert, or update of type, times or shift | Sets `ends_at` = start + duration. Freezes the current price. Stops an appointment outside its shift |
| `appointments_status_rules` | Before insert, or update of status or link | New rows must be `booked`. `booked` → final state only. `completed` / `no_show` only after the start. The link is set one time, to an appointment of the same patient that was booked at or after the cancellation |
| `medical_notes_keep_version` | Before update of a note | Copies the old text into `medical_note_versions` with the editor's login. Sets `updated_at` |
| `payments_rules` | Before insert of a payment | Only a completed appointment. Amount = booked price, or the paid amount for a refund. A refund needs a payment first |

## 4. Values that the database sets (nobody can type them)

Column-level `GRANT INSERT` lets a role send only some columns. The database sets all other columns.

| Role | Can send | The database sets |
|---|---|---|
| Reception, patient app (booking) | `patient_id`, `shift_id`, `doctor_id`, `appointment_type_id`, `starts_at` | `ends_at`, `price_thb`, `booked_at`, `status` |
| Doctor (note) | `appointment_id`, `body` | `written_at`, `updated_at` |
| Doctor (history, through the trigger) | `note_id`, `old_body` | `changed_at`, `changed_by` |
| Reception (payment) | `appointment_id`, `method`, `status` | `amount_thb`, `paid_at` |

Tests 8, 31, 41 and 56 show that a role cannot send a price, a note date, a fake history entry or an amount.

## 5. Changes from v1

| Change | Reason | Test |
|---|---|---|
| `free_slots()` returns only start times in the future | D1 Q1 says "in the future". Before, the function also showed past times of today | 72 |
| A doctor cannot write a note on a cancelled appointment | A cancelled appointment has no visit, so a note on it has no use | 30 |
| The trigger functions and `current_doctor_id()` / `current_patient_id()` have a fixed `search_path` | Before, they worked only when the session had `SET search_path TO medislot`. A real application without this search_path was not able to book (the D4 test found this, D6 entry 13) | 78, 79 |
