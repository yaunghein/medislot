# MediSlot: what you need to know (D1 + D2)

## The case in one line
6 Bangkok clinics. Patients book doctors. Doctors work shifts at different clinics. Appointments last 15 / 30 / 60 min.
**Critical write:** two patients grab the same doctor slot → exactly one wins.
**Twist:** medical notes are sensitive → who can read them?

## Files

See the [README](../README.md) for the full map. The ones to know for the defence:
- `docs/D1_requirements.md`: users, data, 8 questions, business rules, numbers (2 pages); `docs/assumptions.md`: all assumptions
- `schema/schema.sql`: the DDL (runs on an empty Postgres, re-runs cleanly); `schema/D2_schema.md`: diagram, DBML, mapping, rules, 3NF
- `demo/live_demo.sql`: the live demo (double booking, roles and RLS, reschedule, payments); run section by section, it cleans up after itself
- `docs/D5_adr.md`: architecture decisions; `docs/D6_ai_log.md`: AI log

## The 9 tables
```
doctors ──── clinics.head_doctor_id     (each clinic has one head doctor, 1 : 1)
clinics ─┐
         ├─< shifts >── doctors           (doctor ↔ clinic is M:N, via shifts)
         │     │
patients ─┼─< appointments >── appointment_types
               │    └── rescheduled_to_id → appointments (the replacement, 1 : 1)
               │
               ├─< payments               (ledger: paid / failed / refunded; max one paid, one refund)
               │
               └─< medical_notes          (sensitive)
                       └─< medical_note_versions   (old text, kept on every edit)
```
`A ─< B` = one A, many B. The FK sits on the "many" side.

## 5 ideas you must be able to explain

**1. No double-booking = one `EXCLUDE` constraint.**
```sql
EXCLUDE USING gist (doctor_id WITH =, tstzrange(starts_at, ends_at) WITH &&)
WHERE (status <> 'cancelled')
```
"For the same doctor (`=`), time ranges may not overlap (`&&`), ignoring cancelled rows."
- Why not `UNIQUE (doctor_id, starts_at)`? A 15-min visit at 10:15 doesn't start at the same time as a 60-min one at 10:00, but they **overlap**. UNIQUE misses that; EXCLUDE catches it.
- Ranges are `[start, end)`, so 10:00–11:00 and 11:00–11:15 are fine back to back.
- A cancelled appointment frees its time (the `WHERE`).
- `btree_gist` is the extension that lets `=` on an int and `&&` on a range sit in one constraint.
- Under concurrency: the second session **waits**, then gets an error. No retry logic or app check needed (S05: "let the constraint make the bad state impossible").

**2. An appointment must lie inside the doctor's shift → a trigger.**
CHECK sees one row only, and the shift is in another table (S05). The trigger also sets `ends_at = starts_at + duration` and freezes `price_thb`.

**3. Notes are protected in 3 layers.**
| Who | Notes | Patients | Appointments | Payments |
|---|---|---|---|---|
| doctor | read only for patients they treat (RLS), write only on own appointments, edit only their own notes | full | read, update status of own | **permission denied** |
| head doctor (1 per clinic) | as a doctor, **plus read every note of their clinic**; still edits only their own | full | as a doctor | **permission denied** |
| reception | **permission denied** | full, can edit | book / cancel (cannot move: reschedule = cancel + new booking) | read; record paid / failed / refunded (amount set by the database) |
| analyst | **permission denied** | only `patient_id` and `registered_at` (column GRANT): no name, phone, email or birth date | read | read |
| patient app | **read own notes only** (RLS), never write or edit | **own row only** (RLS) | own appointments only: read, book, cancel (RLS); free slots via `free_slots()` | own only (RLS) |

- Layer 1: notes are in **their own table**, so you can lock that table alone.
- Layer 2: `GRANT`/`REVOKE` per role.
- Layer 3: **row-level security**: `current_doctor_id()` maps the Postgres login (`doctors.db_user`) to a doctor.
- Any doctor treating the patient can **read** a note, but only its **author** (the doctor of that appointment) can **edit** it. Every edit first copies the old text into `medical_note_versions` (trigger), so nothing is lost: an audit trail.
- Nobody can **delete** notes, appointments or patients: no role has a `DELETE` grant.
- Doctors can update the **status** only of their **own** appointments (RLS on `appointments`). Without it, `GRANT UPDATE (status)` would let any doctor mark any appointment as a no-show.
- Known limit: superusers and the table owner bypass RLS. Mention this if asked.

**4. 3NF, with 3 copies made on purpose.**
- The clinic is **not** on appointments; it comes from the shift (otherwise it would be a transitive dependency).
- `appointments.doctor_id` is a copy of the shift's doctor, because EXCLUDE needs it in the same row. A composite FK `(shift_id, doctor_id)` keeps it correct.
- `appointments.ends_at` can be calculated, but EXCLUDE needs it. The trigger keeps it correct.
- `appointments.price_thb` is the price **at booking time**, not a duplicate (same idea as `unit_price` in S03).

**5. Every type choice has a reason.**
`NUMERIC` money (float drifts, S02) · `TIMESTAMPTZ` (stored UTC, shown in Bangkok time) · `TEXT` phone (`+66`, leading 0) · unique index on `lower(email)` (S06) · `ON DELETE RESTRICT` everywhere (medical history must never vanish) · email is the only nullable column besides the cancel fields.

## Definitions to say out loud (from D1)
- **Visit** = completed appointment.
- **No-show rate** = no_show / (completed + no_show). Cancelled appointments are left out. Use decimal division.
- **Revenue** = paid payments minus refunds (the amount is the frozen booked price), by Bangkok month of payment. Only completed visits can be paid.
- **Q7** must use a LEFT JOIN, so patients who **never** visited are counted too.
- **Q4 / Q3** group by **Bangkok local** hour and month, not UTC.

## What's tested (all passed)
Each line shows the case, then the result.
- partial overlap (15 min at 10:15 vs 60 min at 10:00): rejected
- one patient in two overlapping appointments (two doctors, two clinics): rejected
- a doctor updating another doctor's appointment status: 0 rows changed
- a doctor updating their own appointment status: OK
- booking outside the shift: rejected
- shift belonging to another doctor: rejected
- doctor in two shifts at once: rejected
- cancelled without a reason: rejected
- duplicate email in different case: rejected
- back-to-back booking: OK
- touching shifts at the same clinic (09-13 + 13-17): rejected; at another clinic: OK
- shift starting 09:10: rejected
- inserting an appointment as `completed`: rejected
- `completed` -> `cancelled`: rejected (final); a future appointment marked `no_show`: rejected
- reception moving an appointment (`UPDATE starts_at`): permission denied
- `reschedule_appointment()` by reception: old cancelled with its cause, new booked, link set: OK
- rescheduling the same old appointment twice: rejected; rescheduling the new one again (chain A -> B -> C): OK
- reschedule into an overlapping time: rejected, and the old appointment stays booked (all-or-nothing)
- changing an existing link: rejected; linking to an old unrelated visit of the same patient: rejected
- patient app rescheduling its own appointment: OK (link set); another patient's appointment: rejected (not visible)
- `cancel_reason = 'rescheduled'`: rejected (no longer a reason); `rescheduled_to_id` pointing to another patient's appointment: rejected; `rescheduled_to_id` on a booked appointment: rejected
- patient app: sees only its patient's appointments and row; reading `license_no`: denied; reading another patient's notes: not visible; booking for another patient: rejected by RLS; cancelling own booking: OK; without `app.patient_id` set: sees nothing
- `free_slots()` lists free start times only, and a cancelled slot shows as free again
- patient app reads its own patient's notes only; editing, writing or reading old versions: permission denied
- a booking starting at 10:07 (off the 15-minute grid): rejected
- cancel, then rebook the same slot: OK
- each doctor sees only notes of patients they treat: OK
- a second doctor treating the same patient reads the note: OK, but editing it: 0 rows changed
- the author edits the note: OK, the old text is saved in `medical_note_versions` with the editor's login
- a doctor deleting a note or reading the version history: permission denied
- the clinic's head doctor reads another doctor's note at their clinic: OK; edits it: 0 rows changed; head of another clinic: sees 0 notes
- a clinic without a head doctor, or one doctor heading two clinics: rejected
- payments: a failed card attempt then a payment: OK, amount = booked price; paying twice, refunding twice, charging a no-show, typing an amount, changing or deleting a payment: rejected; doctors can't read payments; the patient app sees only its own
- reception or the patient app sending a price or booking time: permission denied (the database sets them); a doctor sending a note date or a fake history entry: rejected
- reception deleting an appointment: permission denied
- writing a note on another doctor's appointment: rejected
- reception or analyst reading notes: denied
- analyst reading phone numbers: denied

## Still to do
- Indexes for D3 come later (before/after `EXPLAIN ANALYZE`).
- Doctor login roles (`dr_xxx`) get created in the seed (D3), plus `GRANT ... TO postgres` on Supabase so the demo can `SET ROLE`.
- Seed: past appointments are inserted as `booked`, then updated to completed / no_show / cancelled (the status trigger requires it).
- Replace `schema/dbdiagram.png` with a new screenshot of `schema/schema.dbml` whenever the DBML changes.

## Why TEXT and not VARCHAR
- In PostgreSQL, `TEXT` and `VARCHAR` are stored the same way and are equally fast; `VARCHAR(n)` only adds a length check.
- An arbitrary limit like `VARCHAR(50)` isn't a business rule and rejects real data (long Thai names).
- Real rules are `CHECK`s: names 1–200 characters, phone in E.164 (`+66812345678`: the leading 0 is dropped, max 15 digits, foreign patients fit), email basic format, `db_user` a valid role name.
