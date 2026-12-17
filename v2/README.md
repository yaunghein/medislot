# MediSlot: clinic appointment booking database (v2)

CS206BKK Basics of Databases, final project, Case 1. Harbour.Space Bangkok, December 2026.

MediSlot is a network of 6 private clinics in Bangkok. Patients book doctors. Doctors work shifts at different clinics. Appointments are 15, 30 or 60 minutes long. All data is in one PostgreSQL database.

- **Critical write:** two patients book the same doctor's time at the same moment. Exactly one booking succeeds. An `EXCLUDE` constraint on doctor + time range enforces this.
- **Twist:** medical notes are sensitive. They are in a separate table, behind `GRANT` and row-level security, with one database role for each doctor.

All documents use ASD-STE100 Simplified Technical English (refer to D6, entry 10).

## Folders

Each folder is one deliverable. In each folder, read the files in the order of their numbers.

| Folder | Deliverable | Start with |
|---|---|---|
| `d1/` | Requirements | `d1/01_requirements.md` |
| `d2/` | Schema: DBML, diagram, `schema.sql`, rules, 3NF, access control, 79 tests | `d2/01_schema_overview.md` |
| `d3/` | Seed data, the 8 queries with checks, indexes, `EXPLAIN ANALYZE` | `d3/01_data_and_queries_overview.md` |
| `d4/` | The critical write and the two-session tests | `d4/01_critical_write.md` |
| `d5/` | Architecture decision records | `d5/D5_adr.md` (PDF: `d5/D5_adr.pdf`) |
| `d6/` | AI log (17 entries) | `d6/01_ai_log.md` |
| `d7/` | Slide script, slides, defence questions, twist live demo | `d7/01_slide_script.md` |

## How to run all files

Use PostgreSQL 14 or later. Run each file as the database owner (`postgres`).

| Step | File | Expected result |
|---|---|---|
| 1 | `d2/04_schema.sql` | No errors. 9 tables, 4 `EXCLUDE` constraints, 20 RLS policies |
| 2 | `d2/09_schema_tests.sql` | `79 passed, 0 failed` |
| 3 | `d3/02_seed.sql` | ~180,000 appointments (~400 each weekday, as in D1). It takes about 2 minutes. The last table shows a count for each scenario |
| 4 | `d3/06_indexes.sql` | 3 indexes |
| 5 | `d3/03_queries.sql` | 8 answers. All 8 checks return `ok = t` |
| 6 | `d4/04_two_session_test.sh` | Test 4: 1 success, 19 errors |

Example with psql:

```bash
export PGHOST=localhost PGUSER=postgres
psql -v ON_ERROR_STOP=1 -f d2/04_schema.sql
psql -v ON_ERROR_STOP=1 -f d2/09_schema_tests.sql
psql -v ON_ERROR_STOP=1 -f d3/02_seed.sql
psql -v ON_ERROR_STOP=1 -f d3/06_indexes.sql
psql -v ON_ERROR_STOP=1 -f d3/03_queries.sql
cd d4 && PSQL="psql" ./04_two_session_test.sh
```

On Supabase: enable the `btree_gist` extension first (Database → Extensions).

## Security notes

- Roles: `doctor_role` (+ one role for each doctor), `reception_role`, `analyst_role`, `patient_app_role`. No role can delete.
- Our tables keep no passwords. This repository has no connection strings or keys.
