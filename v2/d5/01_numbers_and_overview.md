# D5. Architecture decision records: MediSlot

Read the D5 files in this order:

| File | Content |
|---|---|
| `01_numbers_and_overview.md` | This file: the numbers and what we store where |
| `02_adr_1_postgres_only.md` | **The required ADR:** PostgreSQL alone, no Redis, no DuckDB, no document store |
| `03_adr_2_backups.md` | Extra ADR: backups, RPO and RTO |
| `04_adr_3_notes_access.md` | Extra ADR: access to the medical notes (the twist) |

## Numbers (from D1)

| Number | Value | Source |
|---|---|---|
| Rows per day (appointments) | ~400 each weekday, ~80 each weekend day (~115,000 each year) | `../d1/03_numbers_and_calculations.md` |
| Peak writes | ~60 bookings in the busiest hour ≈ 0.02 each second (all writes ≈ 0.06 each second) | D1 |
| Peak reads (hottest query) | ~600 free-slot lookups in the busiest hour ≈ 0.2 each second | D1 |
| Size | ~0.25 GB each year, ~1.2 GB after 5 years | D1 |
| Freshness | Free slots and bookings: real time. Reports: next day | D1 |
| Measured: Q1 free slots | 0.4 ms (SQL), ~1 ms through the function (~13 ms for the first call in a new session) | D3, 182,147 appointments |
| Measured: Q2 patient visits | 0.12 ms (10.7 ms without the index) | D3 |
| Measured: slowest reports (Q8 waiting time, Q5 revenue) | ~150 ms, ~140 ms | D3 |
| Measured: 20 bookings for one slot at the same moment | 1 success, 19 errors | D4 |
| RPO / RTO (target) | Lose ≤ 5 minutes of data. Recover in ≤ 1 hour | ADR-2 |

## What we store where

| Data | Store | ADR |
|---|---|---|
| All tables (clinics, doctors, patients, shifts, appointments, payments) | One PostgreSQL database, schema `medislot` | ADR-1 |
| Medical notes and their old versions | The same database, in separate tables, behind `GRANT` + row-level security | ADR-3 |
| Backups | Separate storage: a nightly base backup + WAL files every 5 minutes | ADR-2 |
