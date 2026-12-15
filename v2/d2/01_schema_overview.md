# D2. Schema: overview

This folder contains the MediSlot database schema. It changes the D1 requirements (`../d1/`) into PostgreSQL tables, constraints, triggers and access rules.

Read the D2 files in this order:

| File | Content |
|---|---|
| `01_schema_overview.md` | This file: how to run, the tables, the relationships, D1 → schema |
| `02_schema.dbml` | DBML source of the diagram (dbdiagram.io) |
| `03_dbdiagram.png` | Screenshot of the diagram from dbdiagram.io |
| `04_schema.sql` | The DDL. It runs on an empty PostgreSQL database |
| `05_design_choices.md` | Types, keys and names, with the reasons |
| `06_rules_and_constraints.md` | Each business rule from D1, the object that enforces it, and its test |
| `07_normal_form.md` | 3NF, and the 3 columns that we copy on purpose |
| `08_access_control.md` | The twist: who can read the medical notes, and how the database stops other people |
| `09_schema_tests.sql` | 79 automatic tests of the rules |
| `10_schema_test_results.txt` | The output of the tests: 79 PASS, 0 FAIL |

## 1. How to run

1. Connect to PostgreSQL as the database owner (locally: `postgres`; on Supabase: `postgres`).
2. Run `04_schema.sql` as a script.
   - psql: `psql -v ON_ERROR_STOP=1 -f 04_schema.sql`
   - DBeaver: open the file and push Alt+X.
3. If the script stops at `btree_gist`, enable the extension (Supabase: Database → Extensions → `btree_gist`). Then run the script again.
4. Run `09_schema_tests.sql`. The last result table must show `failed = 0`.

The script drops and makes again only the `medislot` schema. You can run it again at any time. **Caution:** this also deletes the data in the `medislot` schema.

**Check after the run:**

```sql
SELECT
  (SELECT count(*) FROM information_schema.tables WHERE table_schema = 'medislot') AS tables,          -- 9
  (SELECT count(*) FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace
    WHERE n.nspname = 'medislot' AND c.contype = 'x')                               AS exclude_constraints, -- 4
  (SELECT count(*) FROM pg_policies WHERE schemaname = 'medislot')                  AS rls_policies;        -- 20
```

**Tested:** PostgreSQL 17 on an empty database, and again after the seed data and the indexes (D3). All 79 tests passed both times. We also did 2 negative tests. (1) We removed the double-booking constraint: 5 tests failed. (2) We ran tests 78 and 79 on the schema before the search_path fix: both failed. So the tests really check the rules.

## 2. The diagram

![MediSlot ER diagram](03_dbdiagram.png)

If you change `02_schema.dbml`, paste it into dbdiagram.io and replace `03_dbdiagram.png` with a new screenshot.

## 3. The 9 tables

| Table | One row is | Main columns |
|---|---|---|
| `clinics` | One clinic | name, district, head doctor |
| `doctors` | One doctor | name, specialty, licence number, database login (`db_user`) |
| `patients` | One patient | name, phone, email, date of birth, registration time |
| `appointment_types` | One type | code, duration (15 / 30 / 60 min), current price |
| `shifts` | One work period of one doctor at one clinic | doctor, clinic, start, end |
| `appointments` | One booking (the main event table) | patient, shift, doctor, type, start, end, price, status, cancel data, replacement |
| `medical_notes` | One note on one appointment | appointment, text, write time, edit time |
| `medical_note_versions` | One old text of a note | note, old text, edit time, editor |
| `payments` | One money event | appointment, method, amount, status (paid / failed / refunded), time |

## 4. Relationships

```
doctors ──── clinics.head_doctor_id            (1 : 1, each clinic has one head doctor)
clinics ─┐
         ├─< shifts >── doctors                 (doctor ↔ clinic is M : N, through shifts)
         │     │
patients ─┼─< appointments >── appointment_types
               │    └── rescheduled_to_id → appointments   (the replacement, 1 : 1)
               ├─< payments                     (ledger: paid / failed / refunded)
               └─< medical_notes                (sensitive)
                       └─< medical_note_versions (old text of each edit)
```

`A ─< B` = one A has many B. The foreign key is in B (the "many" side).

| Relationship | Type | Foreign key |
|---|---|---|
| clinic → head doctor | 1 : 1 | `clinics.head_doctor_id` (NOT NULL, UNIQUE) |
| doctor ↔ clinic | M : N | junction table `shifts` |
| shift → appointments | 1 : N | `appointments.(shift_id, doctor_id)` (composite) |
| patient → appointments | 1 : N | `appointments.patient_id` |
| type → appointments | 1 : N | `appointments.appointment_type_id` |
| appointment → replacement | 1 : 1 | `appointments.rescheduled_to_id` (UNIQUE) |
| appointment → payments | 1 : N | `payments.appointment_id` |
| appointment → notes | 1 : N | `medical_notes.appointment_id` |
| note → old versions | 1 : N | `medical_note_versions.note_id` |

All foreign keys use `ON DELETE RESTRICT`. The medical history must never disappear.

## 5. From D1 to the schema

| D1 item | Becomes |
|---|---|
| Nouns: clinic, doctor, patient, type, shift, appointment, note, payment | One table each, + `medical_note_versions` for the edit history |
| Facts: name, phone, price, duration, start, end, status, text | Columns with a type (`05_design_choices.md`) |
| "A doctor works shifts at clinics" (M : N) | Junction table `shifts` |
| "A patient books a doctor" (M : N) | Junction table `appointments` |
| "A clinic has one head doctor" (1 : 1) | `clinics.head_doctor_id NOT NULL UNIQUE` |
| Business rules 1–10 | Constraints, triggers, functions, `GRANT` and RLS (`06_rules_and_constraints.md`) |
| Critical write: no double booking | `EXCLUDE` constraint on doctor + time range |
| The twist: who reads notes | Roles, `GRANT` and row-level security (`08_access_control.md`) |
| The 8 questions | Queries in D3. The table below shows the tables that each question needs |

## 6. Tables for each question

| # | Question | Tables |
|---|---|---|
| Q1 | Free slots | `shifts`, `appointments`, `appointment_types`, `clinics` (function `free_slots()`) |
| Q2 | Patient visits | `appointments`, `shifts` → `clinics`, `doctors`, `appointment_types` |
| Q3 | No-show rate | `appointments`, `doctors` |
| Q4 | Busiest hours | `appointments`, `shifts` → `clinics` |
| Q5 | Revenue | `payments`, `appointments`, `shifts` → `clinics` |
| Q6 | Cancellations | `appointments`, `doctors` |
| Q7 | Inactive patients | `patients`, `appointments` (`LEFT JOIN` or `NOT EXISTS`) |
| Q8 | Waiting time | `appointments`, `appointment_types` |

All 8 questions can be answered with these tables. Performance indexes are not in D2. We add them in D3, with `EXPLAIN ANALYZE` before and after.

## 7. Functions

| Function | What it does | Rights |
|---|---|---|
| `free_slots(doctor, day, type_code)` | Q1: free start times in the future, without patient data | `SECURITY DEFINER` (reads all appointments, returns only times) |
| `reschedule_appointment(old_id, new_start, ...)` | Cancels, books and links in one call. If one step fails, nothing changes | Runs as the caller, so `GRANT` and RLS stay active |
| `current_doctor_id()` | Changes the database login into a `doctor_id` (for RLS) | Caller |
| `current_patient_id()` | Reads `app.patient_id` from the app session (for RLS) | Caller |
