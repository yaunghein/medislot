# MediSlot: clinic appointment booking database

CS206BKK (Basics of Databases) final project, Harbour.Space Bangkok, December 2026.
Case 1: a network of 6 private clinics in Bangkok. Patients book doctors, doctors work shifts at different
clinics, appointments are 15, 30 or 60 minutes long. Everything lives in one PostgreSQL database.

- **Critical write:** two patients book the same doctor's time at the same moment; exactly one succeeds
  (an `EXCLUDE` constraint on doctor + time range).
- **Twist:** medical notes are sensitive: separate table, `GRANT` per role, row-level security, one
  database role per doctor.

## Deliverables

| # | Deliverable | Where |
|---|---|---|
| D1 | Requirements (2 pages) | [docs/D1_requirements.md](docs/D1_requirements.md) ([PDF](docs/D1_requirements.pdf)), all assumptions in [docs/assumptions.md](docs/assumptions.md) |
| D2 | Schema: diagram, DBML, mapping, rules, normal form | [schema/D2_schema.md](schema/D2_schema.md) ([PDF](schema/D2_schema.pdf)), [schema/schema.sql](schema/schema.sql), [schema/schema.dbml](schema/schema.dbml), [schema/dbdiagram.png](schema/dbdiagram.png) |
| D3 | Data and queries | [data/](data/) and [queries/](queries/) (in progress) |
| D4 | Critical write, two-session test | [demo/](demo/) (in progress; the rule itself is shown in `live_demo.sql`, section 2) |
| D5 | Architecture decision records | [docs/D5_adr.md](docs/D5_adr.md) ([PDF](docs/D5_adr.pdf)) |
| D6 | AI log | [docs/D6_ai_log.md](docs/D6_ai_log.md) |
| D7 | Slides | [slides/](slides/) (in progress) |

Defence preparation: [docs/defence_notes.md](docs/defence_notes.md).

## Tables

`clinics`, `doctors`, `patients`, `appointment_types`, `shifts` (doctor ↔ clinic), `appointments`
(the main event table, patient ↔ doctor), `medical_notes`, `medical_note_versions` (edit history),
`payments` (a ledger: paid, failed, refunded).

![MediSlot ER diagram](schema/dbdiagram.png)

## How to run

Tested on PostgreSQL 16 and on Supabase, using DBeaver.

1. Open `schema/schema.sql` on your database connection and run it as a script (DBeaver: Alt+X).
   It drops and recreates only the `medislot` schema, so it can be re-run.
   If it fails on `btree_gist`, enable that extension (Supabase: Database → Extensions) and run it again.
2. Check: 9 tables, 4 `EXCLUDE` constraints, and the RLS policies:
   ```sql
   SELECT
     (SELECT count(*) FROM information_schema.tables WHERE table_schema = 'medislot') AS tables,
     (SELECT count(*) FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace
        WHERE n.nspname = 'medislot' AND c.contype = 'x') AS exclude_constraints,
     (SELECT count(*) FROM pg_policies WHERE schemaname = 'medislot') AS rls_policies;
   ```
3. Run `demo/live_demo.sql` one section at a time. Some statements are meant to fail (each has a comment
   saying why); in DBeaver choose "Ignore". The demo removes its own data at the end.

On Supabase you log in as `postgres`, the table owner, which bypasses row-level security. The demo uses
`SET ROLE` to act as a doctor, reception or the patient app.

## Security notes

- Roles: `doctor_role` (plus one role per doctor), `reception_role`, `analyst_role`, `patient_app_role`.
  No role can delete anything.
- No passwords are stored in our tables, and no connection strings or keys are committed to this repository
  (see `.gitignore`).
