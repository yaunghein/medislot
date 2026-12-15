# D2. Schema: MediSlot

- DDL: [`schema.sql`](schema.sql). It runs on an empty PostgreSQL 14+ database and can be re-run.
- Diagram: [`dbdiagram.png`](dbdiagram.png), made in dbdiagram.io from the DBML below.

![MediSlot ER diagram](dbdiagram.png)

## DBML

```dbml
Project MediSlot {
  database_type: 'PostgreSQL'
  Note: '6 clinics in Bangkok. THB. Times stored as timestamptz (UTC), reported in Asia/Bangkok. Functions (not drawn): free_slots(), reschedule_appointment(). Roles: doctor_role, reception_role, analyst_role, patient_app_role. No role has DELETE on any table.'
}

Table clinics {
  clinic_id int [pk, increment]
  name text [not null, unique]
  district text [not null]
  head_doctor_id int [not null, unique, ref: - doctors.doctor_id, note: 'one head per clinic; reads all notes of this clinic (RLS), edits none']
}

Table doctors {
  doctor_id int [pk, increment]
  full_name text [not null]
  specialty text [not null]
  license_no text [not null, unique]
  db_user text [not null, unique, note: 'Postgres login; RLS uses it to find "my" doctor_id. CHECK: valid lower-case role name']
}

Table patients {
  patient_id int [pk, increment]
  full_name text [not null]
  phone text [not null, note: 'CHECK: international E.164 format, e.g. +66812345678']
  email text [note: 'NULL allowed; unique on lower(email); CHECK: basic format, max 254 characters']
  date_of_birth date [not null]
  registered_at timestamptz [not null, default: `now()`]
  indexes {
    `lower(email)` [unique]
  }
  Note: 'PERSONAL DATA (name, phone, email, date of birth): doctors and reception read it; the patient app only its own row; analysts only patient_id and registered_at.'
}

Table appointment_types {
  appointment_type_id int [pk, increment]
  type_code text [not null, unique, note: 'consultation / checkup / procedure']
  duration_min int [not null, note: 'CHECK IN (15, 30, 60)']
  price_thb numeric(10,2) [not null, note: 'current list price, CHECK >= 0']
}

Table shifts {
  shift_id int [pk, increment]
  doctor_id int [not null, ref: > doctors.doctor_id]
  clinic_id int [not null, ref: > clinics.clinic_id]
  starts_at timestamptz [not null, note: 'CHECK: on the 15-minute grid']
  ends_at timestamptz [not null, note: 'CHECK: after starts_at, on the 15-minute grid']
  indexes {
    (shift_id, doctor_id) [unique, note: 'target of composite FK']
  }
  Note: '''
  EXCLUDE: one doctor cannot have two overlapping shifts.
  EXCLUDE with tstzrange(starts_at, ends_at, '[]'): shifts that touch at the SAME clinic are rejected (enter 09-17 as one shift).
  '''
}

Table appointments {
  appointment_id int [pk, increment]
  patient_id int [not null, ref: > patients.patient_id]
  shift_id int [not null]
  doctor_id int [not null, note: 'copy of shifts.doctor_id, kept correct by composite FK']
  appointment_type_id int [not null, ref: > appointment_types.appointment_type_id]
  starts_at timestamptz [not null, note: 'CHECK: on the 15-minute grid']
  ends_at timestamptz [not null, note: 'trigger: starts_at + duration']
  price_thb numeric(10,2) [not null, note: 'price frozen at booking time']
  booked_at timestamptz [not null, default: `now()`]
  status text [not null, default: 'booked', note: 'booked / completed / cancelled / no_show']
  cancelled_at timestamptz [note: 'NOT NULL only when cancelled; CHECK: between booked_at and starts_at']
  cancel_reason text [note: "NOT NULL only when cancelled; CHECK IN ('patient_request','doctor_unavailable','other')"]
  rescheduled_to_id int [unique, ref: - appointments.appointment_id, note: 'the replacement appointment; only on cancelled rows; same patient (trigger)']
  Note: '''
  EXCLUDE USING gist (doctor_id =, tstzrange(starts_at, ends_at) &&) WHERE status <> 'cancelled'
  -> no overlapping active appointments per doctor (the critical write).
  EXCLUDE USING gist (patient_id =, tstzrange(starts_at, ends_at) &&) WHERE status <> 'cancelled'
  -> a patient is never in two appointments at once.
  Trigger: appointment must lie inside its shift; sets ends_at and the frozen price.
  Status trigger: insert as booked; booked -> cancelled (before start) or completed / no_show (after start); final states never change.
  rescheduled_to_id: set once, never changed; reschedule_appointment() cancels + books + links in one call.
  RLS: a doctor updates only their own appointments; the patient app sees, books and cancels only its own patient's.
  '''
}

Ref: appointments.(shift_id, doctor_id) > shifts.(shift_id, doctor_id)

Table payments {
  payment_id int [pk, increment]
  appointment_id int [not null, ref: > appointments.appointment_id]
  method text [not null, note: "CHECK IN ('cash','card','qr','insurance')"]
  amount_thb numeric(10,2) [not null, note: 'CHECK > 0; set by the trigger: booked price, or the paid amount for a refund']
  status text [not null, note: "CHECK IN ('paid','failed','refunded')"]
  paid_at timestamptz [not null, default: `now()`]
  Note: '''
  A ledger like orbit.payments: one row per money event, never updated or deleted.
  Partial unique indexes: one 'paid' and one 'refunded' row per appointment at most (failed attempts can repeat).
  Trigger: only completed appointments are charged; the amount is the booked price (a refund = the paid amount).
  '''
}

Table medical_notes {
  note_id int [pk, increment]
  appointment_id int [not null, ref: > appointments.appointment_id]
  body text [not null]
  written_at timestamptz [not null, default: `now()`]
  updated_at timestamptz [note: 'NULL until the author edits the note']
  Note: 'MOST SENSITIVE (personal health data). Row-level security: every doctor who treats the patient can read; only the author (the appointment doctor) can write and edit; the patient (through the app) can read their own notes only. No DELETE for anyone.'
}

Table medical_note_versions {
  version_id int [pk, increment]
  note_id int [not null, ref: > medical_notes.note_id]
  old_body text [not null]
  changed_at timestamptz [not null, default: `now()`]
  changed_by text [not null, note: 'Postgres login of the editor']
  Note: 'Filled by a trigger before every edit. Doctors can INSERT only (through the trigger); nobody but the owner/auditor can read it.'
}
```

## From requirements to schema (mapping)

| Requirement (from [`D1_requirements.md`](../docs/D1_requirements.md)) | Becomes |
|---|---|
| Nouns: clinic, doctor, patient, appointment type, shift, appointment, medical note, payment | one table each (+ `medical_note_versions` for edit history) |
| Facts: name, phone, price, duration, start / end, status, note text | columns with types: `text`, `numeric(10,2)` THB, `timestamptz` UTC, `text` + `CHECK` |
| "a doctor works shifts at clinics" (M:N) | junction table `shifts` (doctor, clinic, time range) |
| "a patient books a doctor" (M:N) | junction table `appointments` (patient, shift + doctor, type, time) |
| "a clinic has one head doctor" (1:1) | `clinics.head_doctor_id NOT NULL UNIQUE` |
| "a note belongs to an appointment" (1:N) | `medical_notes.appointment_id` FK |
| "a visit is paid, maybe after a failed attempt, maybe refunded" (1:N) | `payments.appointment_id` FK + partial unique indexes |
| Business rules | constraints and triggers: see "How the rules are enforced" and D1 "Business rules" |
| Critical write: no double booking | `EXCLUDE` on doctor + time range (checks the doctor's overlapping active appointments; a concurrent overlapping insert waits, then fails) |
| The 8 questions | queries over the tables below; the critical ones get indexes in D3 |
| "who can read the notes" (the twist) | roles, `GRANT`, row-level security |

### Tables each question needs

| # | Question | Tables |
|---|---|---|
| Q1 | Free slots | `shifts`, `appointments`, `appointment_types` (function `free_slots()`) |
| Q2 | Patient visits | `appointments`, `shifts` → `clinics`, `doctors`, `appointment_types` |
| Q3 | No-show rate | `appointments`, `doctors` |
| Q4 | Busiest hours | `appointments`, `shifts` → `clinics` |
| Q5 | Revenue | `payments`, `appointments`, `shifts` → `clinics` |
| Q6 | Cancellations | `appointments`, `doctors` |
| Q7 | Inactive patients | `patients`, `appointments` (LEFT JOIN) |
| Q8 | Waiting time | `appointments`, `appointment_types` |

## Types

- **Text is `TEXT`, never `VARCHAR(n)`.** In PostgreSQL, `TEXT` and `VARCHAR` are stored the same way and are equally fast; `VARCHAR(n)` only adds a length limit. A number like 50 isn't a business rule, and a limit that is too small rejects real data (long Thai names, double surnames). Where a length or format **is** a rule, it's a `CHECK`, which names the rule and is easier to change later:
  - names, specialty, district, licence number: not empty, with a sensible maximum (100–200 characters, 30 for licence numbers);
  - `patients.phone`: international **E.164** format, `CHECK (phone ~ '^\+[1-9][0-9]{7,14}$')`: a `+`, a country code and at most 15 digits, no spaces. `081-234-5678` is stored as `+66812345678` (the leading 0 is dropped), a Bangkok landline as `+6621234567`, and foreign patients fit too. One format means the same phone is always the same text, so searching by phone works;
  - `patients.email`: a basic `x@y.z` format and at most 254 characters (the standard maximum);
  - `doctors.db_user`: a valid lower-case Postgres role name, because a role is created from it;
  - `status`, `cancel_reason`, `method`, `type_code`: a fixed list or pattern (`CHECK ... IN (...)`).
- **Money** is `NUMERIC(10,2)` in THB (exact, never `float`). **Moments** are `TIMESTAMPTZ` (stored in UTC, shown in Bangkok time). **Date of birth** is a `DATE` (a day, not a moment), from 1900 on.

## Keys

Every table has a surrogate integer key (`GENERATED BY DEFAULT AS IDENTITY`), named `<table>_id`, because names, emails and licence numbers can change and one consistent style is easier to read and join. Natural values that must be unique still get `UNIQUE`: clinic name, licence number, `db_user`, `lower(email)`, and `appointment_types.type_code` ('consultation', 'checkup', 'procedure'), which functions like `free_slots()` accept so callers can use readable codes.

## Relationships

| Relationship | Cardinality | FK lives in |
|---|---|---|
| clinic → head doctor | 1 : 1 | `clinics.head_doctor_id` (NOT NULL, UNIQUE) |
| clinic → shifts | 1 : N | `shifts.clinic_id` |
| doctor → shifts | 1 : N | `shifts.doctor_id` |
| shift → appointments | 1 : N | `appointments.(shift_id, doctor_id)` |
| patient → appointments | 1 : N | `appointments.patient_id` |
| type → appointments | 1 : N | `appointments.appointment_type_id` |
| appointment → payments | 1 : N (at most one paid, one refund) | `payments.appointment_id` |
| appointment → medical notes | 1 : N | `medical_notes.appointment_id` |
| medical note → old versions | 1 : N | `medical_note_versions.note_id` |

Doctors ↔ clinics is M : N, resolved through `shifts`. Every FK is `ON DELETE RESTRICT`: patient and medical history must never disappear silently.

## How the rules are enforced

| Rule | Enforced by |
|---|---|
| No overlapping active appointments per doctor (critical write) | `EXCLUDE USING gist ... WHERE status <> 'cancelled'` |
| A patient isn't in two active appointments at once | second `EXCLUDE` on `appointments` (`patient_id`) |
| A doctor isn't in two shifts at once | `EXCLUDE` on `shifts` |
| The appointment's doctor is the shift's doctor | composite FK `(shift_id, doctor_id)` |
| The appointment lies inside its shift; end = start + duration; price frozen | `BEFORE` trigger (needs other tables; CHECK sees one row only) |
| Cancel time and reason exist **only** when cancelled | `CHECK ((status='cancelled') = (cancelled_at IS NOT NULL))`, same for the reason |
| Valid status, duration, price ≥ 0, booked before the visit, cancelled before the visit | `CHECK` |
| Status only moves forward (booked -> cancelled / completed / no_show; completed and no-show only after the start) | `BEFORE INSERT OR UPDATE OF status` trigger |
| Shifts on the 15-minute grid; touching shifts at the same clinic must be one shift | `CHECK` + `EXCLUDE ... tstzrange(starts_at, ends_at, '[]')` |
| Rescheduling never moves an appointment | reception and the patient app may only `UPDATE (status, cancelled_at, cancel_reason, rescheduled_to_id)` |
| A rescheduled appointment points to its replacement, of the same patient, booked at or after the cancellation, and keeps its real cause | `rescheduled_to_id` FK (UNIQUE), `CHECK (rescheduled_to_id IS NULL OR status = 'cancelled')`, status trigger |
| An appointment is rescheduled at most once (the link can't change) | status trigger |
| Cancel + rebook + link happen together or not at all | `reschedule_appointment()` function (one statement, runs with the caller's rights so RLS still applies) |
| The patient app sees, books and cancels only its own patient's data | `patient_app_role` + RLS on `appointments` and `patients` (`current_patient_id()`) |
| Free slots shown without revealing who booked | `free_slots()` function, `SECURITY DEFINER`, returns times only |
| Appointments start on the 15-minute grid (10:00, 10:15, …) that Q1 offers | `CHECK (extract(epoch FROM starts_at)::bigint % 900 = 0)` |
| One email per patient, case-insensitive | unique index on `lower(email)` |
| Only treating doctors and the patient themselves read notes; reception and analysts can't | roles + `GRANT` + row-level security (patient app: `SELECT` only, own notes) |
| Each clinic has exactly one head doctor; the head reads every note of that clinic but can't edit it | `clinics.head_doctor_id NOT NULL UNIQUE` + RLS read policy `head_doctor_reads_clinic_notes`; the edit policy still requires the author |
| Only the author edits a note; every old version is kept | RLS `FOR UPDATE` policy + `BEFORE UPDATE` trigger writing `medical_note_versions` |
| Nothing is ever deleted | no role has `DELETE` on any table; FKs are `ON DELETE RESTRICT` |
| Names are never empty; phone numbers are international (E.164); emails have a basic valid format | `CHECK` (see "Types") |
| Nobody can set a price, booking time, end time or status when booking | column-level `GRANT INSERT (patient_id, shift_id, doctor_id, appointment_type_id, starts_at)` for reception and the patient app; the rest comes from defaults and the trigger |
| A note's date and its history can't be faked | doctors may insert only `(appointment_id, body)` into notes and `(note_id, old_body)` into the history; RLS accepts a history row only if it is the note's real current text (what the edit trigger copies) |
| Analysts can't see patient names, phones, emails or birth dates | column-level `GRANT` (only `patient_id`, `registered_at`) |
| A doctor changes the status only of their own appointments | row-level security on `appointments` (`doctor_id = current_doctor_id()`) |
| Only completed visits are charged; the amount is the booked price (refund = the paid amount) | `BEFORE INSERT` trigger on `payments`; reception may only send `(appointment_id, method, status)` |
| A visit is paid at most once and refunded at most once | partial unique indexes on `payments (appointment_id) WHERE status = 'paid'` / `'refunded'` |
| Payments are never changed or deleted (a refund is a new row) | no role has `UPDATE` or `DELETE` on `payments` |
| Reception and analysts read payments; the patient app only its own; doctors none | `GRANT` + row-level security |

Performance indexes are added in D3 (before/after `EXPLAIN ANALYZE`). The `EXCLUDE` constraints already create GiST indexes on `(doctor_id, time range)`.

## Normal form (3NF)

**Functional dependencies of the 3 most complex tables**

- `appointments`: `appointment_id → patient_id, shift_id, doctor_id, appointment_type_id, starts_at, ends_at, price_thb, booked_at, status, cancelled_at, cancel_reason, rescheduled_to_id`
- `shifts`: `shift_id → doctor_id, clinic_id, starts_at, ends_at`
- `medical_notes`: `note_id → appointment_id, body, written_at, updated_at`
- `payments`: `payment_id → appointment_id, method, amount_thb, status, paid_at`

Every non-key column depends on the key, the whole key (all keys are single columns), and nothing but the key. The clinic is **not** stored on appointments: it comes from `shift_id → clinic_id`.

**Deliberate denormalisation** (each with a reason and a guard)

| Column | Strictly derivable from | Why we store it | Kept correct by |
|---|---|---|---|
| `appointments.doctor_id` | `shift_id → doctor_id` | the `EXCLUDE` constraint must see the doctor in the same row | composite FK to `shifts (shift_id, doctor_id)` |
| `appointments.ends_at` | `starts_at + type duration` | the `EXCLUDE` needs the time range in the same row | trigger recomputes it on every change |
| `appointments.price_thb` | not redundant | price **at booking time**; list prices change later | filled by trigger on insert, never updated |
